"""Stress test release review using alternate renders of the same four clips."""
import argparse
import json
import os
from pathlib import Path
import subprocess

if __package__:
    from .occlusion import challenge, comparison, FRESH
    from .independent import CACHE, DATA
    from .quality import frozen, valid_number
else:
    from occlusion import challenge, comparison, FRESH
    from independent import CACHE, DATA
    from quality import frozen, valid_number

OUTPUT = CACHE.parent / "separation"
FILTERS = {"mirror": "hflip", "crop": "crop=trunc(iw*0.45)*2:trunc(ih*0.45)*2",
           "reverse": "reverse,setpts=PTS-STARTPTS"}


def cases():
    for spec, folder, category in [(comparison()[0], CACHE, "Severe occlusion"),
                                   (challenge()[0], FRESH, None)]:
        for case in spec["cases"]:
            if not (case.get("action") if category is None else case["category"] == category):
                continue
            for variant in FILTERS:
                label = dict(file=case["id"] + "-" + variant + ".mp4", view=case["view"], hand=case["hand"],
                             absent=case["absent"], timesMS={e: t * 1000 / spec["fps"] for e,t in case["frames"].items()},
                             action=case.get("action", "shot"))
                if variant == "mirror":
                    swap = {"Left": "Right", "Right": "Left"}
                    label["view"] = swap.get(label["view"], label["view"])
                    label["hand"] = swap[label["hand"]]
                elif variant == "reverse":
                    label.update(absent=["Release"], timesMS={})
                yield folder / (case["id"] + ".mp4"), variant, label, case["end"] - case["start"]


def prepare():
    OUTPUT.mkdir(exist_ok=True, parents=True)
    labels = []
    for source, variant, label, _ in cases():
        subprocess.run([os.environ.get("FFMPEG", "ffmpeg"), "-nostdin", "-v", "error", "-y",
                        "-i", source, "-an", "-map_metadata", "-1", "-vf", FILTERS[variant],
                        "-c:v", "libx264", "-crf", "15", "-pix_fmt", "yuv420p", OUTPUT / label["file"]],
                       check=True)
        labels.append(label)
    path = OUTPUT / "labels.json"
    path.write_text(json.dumps(labels, indent=2) + "\n")
    return path


def saved():
    primary = frozen(DATA / "separation-0.9.7.json",
                     "060fb626fbb0bbbe35f82c09aef25063a4a182d61f814060fddca461ea6e7a4a")
    variants = frozen(DATA / "stress-0.9.7.json",
                      "b171e329ee46c5cb3c624b598007d5e325cfb2e7026ab687bb7bd9053d0f0b90")
    return primary, variants


def report(rows):
    by_file = {p["file"]: p for p in rows}
    expected = list(cases())
    if len(by_file) != len(rows) or set(by_file) != {label["file"] for _, _, label, _ in expected}:
        raise ValueError("Missing, duplicate or extra render")
    result = {}
    for _, variant, label, count in expected:
        p = by_file[label["file"]]
        if p["frames"] != count or p["modelFrames"] != count:
            raise ValueError("Incomplete render " + p["file"])
        ms = p["timesMS"].get("Release")
        if ms is not None and (not valid_number(ms) or not 0 <= ms < count * 1000 / 30):
            raise ValueError("Invalid release time")
        if p.get("actionReview") and (p["timesMS"] or p["assisted"]):
            raise ValueError("Action review cannot carry shot estimates")
        if "flightReviewFrame" in p:
            cue = p["flightReviewFrame"]
            if type(cue) is not int or not 0 <= cue < count or ms is not None:
                raise ValueError("Invalid review cue")
        if "separationEvidence" in p:
            # Legacy captures offered assisted times. Current runs only navigate.
            if ms is None:
                if "flightReviewFrame" not in p or p.get("actionReview") is not True:
                    raise ValueError("Expected navigation without timing estimates")
            elif "Release" not in p["assisted"] or p.get("actionReview"):
                raise ValueError("Invalid separation estimate")
        if ms is None:
            status = "navigation" if "flightReviewFrame" in p else "none"
        elif variant == "reverse" or label["action"] == "pass":
            status = "false positive"
        elif abs(ms - label["timesMS"]["Release"]) > 2 * 1000 / 30 + 1e-6:
            status = "outside"
        else:
            status = "assisted" if "Release" in p["assisted"] else "automatic"
        # Reversed footage is a direction control, never another shot.
        bucket = variant if variant == "reverse" or label["action"] == "shot" else label["action"]+"-"+variant
        group = result.setdefault(bucket, {})
        group[status] = group.get(status, 0) + 1
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--prepare", action="store_true")
    parser.add_argument("--predictions", type=Path)
    args = parser.parse_args()
    if not args.prepare and not args.predictions:
        for stage, rows in saved()[1].items():
            print(stage, report(rows))
    if args.prepare:
        print(prepare())
    if args.predictions:
        print(report(json.loads(args.predictions.read_text())))
