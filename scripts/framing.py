"""Replay a four-shot framing test. Variants of one attempt share a label."""
import argparse
import json
import os
from pathlib import Path
import subprocess

if __package__:
    from .holdout import ROOT, prepare, score
    from .independent import DATA, check_sources
    from .occlusion import challenge, comparison
    from .quality import frozen, valid_number
else:
    from holdout import ROOT, prepare, score
    from independent import DATA, check_sources
    from occlusion import challenge, comparison
    from quality import frozen, valid_number

MANIFEST = "0887ecddcba5cd59303fc4c40a64c70c8bbc4e8bb3e5bd67ddc667cf204ec43d"
RESULTS = "0b0006414ea053560879353f2f21e18366441bd5d6ad336b505d3d8ef3e6e231"
CACHE = ROOT / ".build/v098"
# These two lift frames were annotated during diagnosis, after the first
# release benchmark. Never include these in the first-run timing score.
DIAGNOSTIC_LIFTS = {"red-a": 20, "red-b": 18}


def manifest():
    spec = frozen(DATA / "red.json", MANIFEST)
    earlier, contested = comparison()[0], challenge()[0]
    all_sources = {**earlier["sources"], **contested["sources"], **spec["sources"]}
    if len(all_sources) != sum(len(s["sources"]) for s in (spec, earlier, contested)):
        raise ValueError("Duplicated source key")
    check_sources(dict(spec, sources=all_sources, cases=spec["cases"] + earlier["cases"] + contested["cases"]))
    return spec


def variants(spec):
    for case in spec["cases"]:
        if "Release" not in case["frames"]:
            continue
        w, h, x, y = map(int, case["crop"].split(":"))
        for tag, crop in [("wide", f"{w+340}:{h+188}:{x-170}:{max(0,y-94)}"),
                          ("mirror", case["crop"]), ("off", f"{w+230}:{h}:{x-210}:{y}")]:
            yield dict(case, id=case["id"] + "-" + tag, crop=crop,
                       hand="Left" if tag == "mirror" else case["hand"])


def prepare_views(spec):
    labels = []
    for c in variants(spec):
        name = c["id"] + ".mp4"
        mirror = ",hflip" if c["id"].endswith("-mirror") else ""
        filters = (f"fps={spec['fps']},trim=start_frame={c['start']}:end_frame={c['end']},"
                   f"setpts=PTS-STARTPTS,crop={c['crop']}{mirror},setsar=1")
        subprocess.run([os.environ.get("FFMPEG", "ffmpeg"), "-nostdin", "-v", "error", "-y",
                        "-i", CACHE / c["source"], "-an", "-map_metadata", "-1", "-vf", filters,
                        "-c:v", "libx264", "-crf", "15", "-pix_fmt", "yuv420p", CACHE / name], check=True)
        labels.append(dict(file=name, view=c["view"], hand=c["hand"], absent=[],
                           timesMS={"Release": c["frames"]["Release"] * 1000 / spec["fps"]}))
    path = CACHE / "views.json"
    path.write_text(json.dumps(labels, indent=2) + "\n")
    return path


def audit(spec, rows):
    cases = spec["cases"] + list(variants(spec))
    scores = score(dict(spec, cases=cases), rows)
    by_file = {p["file"]: p for p in rows}
    result = {"original": [0, 0], "renders": [0, 0], "automatic": 0, "false_alarms": [0, 0],
              "lift_frames": {key: [] for key in DIAGNOSTIC_LIFTS}}
    for case in cases:
        key = case["id"]
        p = by_file[key + ".mp4"]
        times = p["timesMS"]
        if any(not valid_number(t) or not 0 <= t < p["frames"] * 1000 / spec["fps"] for t in times.values()):
            raise ValueError("Invalid event time")
        if not set(p["assisted"]) <= set(times):
            raise ValueError("Orphaned review flag")
        if "Release" not in case["frames"]:
            group = result["false_alarms"]
            group[0] += int(any(scores[key, e][0] == "false positive" for e in case["absent"]))
            group[1] += 1
            continue
        group = result["original" if case in spec["cases"] else "renders"]
        group[1] += 1
        if scores[key, "Release"][0] == "within":
            group[0] += 1
            result["automatic"] += int("Release" not in p["assisted"])
        base = key if case in spec["cases"] else key.rsplit("-", 1)[0]
        if base in DIAGNOSTIC_LIFTS:
            lift = times.get("Ball lift")
            result["lift_frames"][base].append(None if lift is None else round(lift*spec["fps"]/1000))
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--video", action="store_true")
    parser.add_argument("--offline", action="store_true")
    parser.add_argument("--predictions", type=Path, nargs=2, metavar=("ORIGINAL", "VIEWS"))
    args = parser.parse_args()
    spec = manifest()
    for name, rows in frozen(DATA / "framing-0.9.8.json", RESULTS).items():
        print(name, audit(spec, rows))
    if args.video:
        os.chdir(ROOT)
        subprocess.run(["scripts/model.sh", "--check"], check=True)
        labels = [prepare(spec, args.offline, CACHE), prepare_views(spec)]
        args.predictions = [CACHE / "current.json", CACHE / "current-views.json"]
        for source, out in zip(labels, args.predictions):
            subprocess.run(["scripts/mac.sh", "test", "--benchmark", source, out], check=True,
                           env={**os.environ, "LC_ALL": "C"})
    if args.predictions:
        print("current", audit(spec, [row for f in args.predictions for row in json.loads(f.read_text())]))


if __name__ == "__main__":
    main()
