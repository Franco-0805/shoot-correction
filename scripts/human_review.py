"""Build a self-contained frame picker or score a separate reviewer export."""
import argparse
import base64
import json
import os
from pathlib import Path
import subprocess
import tempfile

if __package__:
    from .framing import CACHE, DATA, MANIFEST, RESULTS, frozen, manifest
else:
    from framing import CACHE, DATA, MANIFEST, RESULTS, frozen, manifest

EVENTS = ("Ball lift", "Release")
BATCH = "arc-098-" + MANIFEST
REVIEW = "5ea5bc4c0bef4a2deba8b2934cd1c0b160a0983d993c53c025c2c333ab60f6f3"
REPLAY = "ca4c816c100e54ef9314a24be6e80c32fcb2b65d3785f4f28122f50085c36cda"
PLAYERS = {"red-a": "中间红衣 9 号", "red-b": "中间红衣 15 号",
           "red-c": "中间红衣 5 号", "red-d": "前排 4 号身后的红衣 14 号"}


def shots():
    spec = manifest()
    return [dict(id=c["id"], player=PLAYERS[c["id"]], count=c["end"] - c["start"])
            for c in spec["cases"] if c["id"] in PLAYERS]


def estimates(rows=None, suffix=""):
    if rows is None:
        rows = frozen(DATA / "framing-0.9.8.json", RESULTS)["after"]
    model = {}
    for shot in shots():
        key = shot["id"]
        matches = [p for p in rows if p["file"] == key + suffix + ".mp4"]
        if len(matches) != 1 or matches[0]["frames"] != shot["count"]:
            raise ValueError("Wrong or missing prediction for " + key)
        times = matches[0]["timesMS"]
        if any(type(t) not in (float, int) or not 0 <= t < shot["count"] * 1000 / 30 for t in times.values()):
            raise ValueError("Invalid prediction time for " + key)
        model[key] = {e: round(times[e] * 0.03) for e in EVENTS if e in times}
    return model


def score_review(review, rows=None, suffix=""):
    """Unclear labels are excluded. Missing estimates still count against coverage."""
    if (not isinstance(review, dict) or review.get("batch") != BATCH or review.get("fps") != 30 or review.get("complete") is not True
            or not isinstance(review.get("labels"), dict) or set(review["labels"]) != set(PLAYERS)):
        raise ValueError("Wrong batch or incomplete review")
    model = estimates(rows, suffix)
    out = {e: {"within_two_frames": 0, "visible": 0, "errors_frames": {}} for e in EVENTS}
    for shot in shots():
        key = shot["id"]
        marks = review["labels"][key]
        if not isinstance(marks, dict) or set(marks) != set(EVENTS):
            raise ValueError("Missing event for " + key)
        for e, frame in marks.items():
            if frame == "unclear":
                continue
            if type(frame) is not int or not 0 <= frame < shot["count"]:
                raise ValueError("Invalid frame for " + key)
            result = out[e]
            result["visible"] += 1
            error = model[key][e] - frame if e in model[key] else None
            result["errors_frames"][key] = error
            result["within_two_frames"] += int(error is not None and abs(error) <= 2)
        if "unclear" not in marks.values() and marks[EVENTS[0]] >= marks[EVENTS[1]]:
            raise ValueError("Expected lift before release for " + key)
    return out


def build():
    ffmpeg = os.environ.get("FFMPEG", "ffmpeg")
    clips = shots()
    with tempfile.TemporaryDirectory(dir=CACHE) as folder:
        for shot in clips:
            name = shot["id"]
            subprocess.run([ffmpeg, "-nostdin", "-v", "error", "-i", CACHE/(name+".mp4"),
                            "-vf", "fps=30", "-q:v", "3", "-start_number", "0",
                            Path(folder)/(name+"-%03d.jpg")], check=True)
            images = sorted(Path(folder).glob(name+"-*.jpg"))
            if len(images) != shot["count"]:
                raise ValueError("Unexpected decoded length for " + name)
            shot["images"] = [base64.b64encode(f.read_bytes()).decode() for f in images]
    page = Path(__file__).with_name("human_review.html").read_text()
    payload = dict(batch=BATCH, clips=clips, estimates=estimates())
    target = CACHE/"human-review.html"
    target.write_text(page.replace("__ARC_DATA__", json.dumps(payload, separators=(",", ":"))))
    print(target)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--score", type=Path)
    parser.add_argument("--predictions", type=Path, help="Score benchmark output instead of the original run")
    parser.add_argument("--compare", action="store_true", help="Compare the two frozen runs on the second labels")
    args = parser.parse_args()
    if args.predictions and not args.score:
        parser.error("--predictions requires --score")
    if args.compare:
        if args.score:
            parser.error("--compare uses the saved second review")
        review = frozen(DATA / "reviewer-0.9.8.json", REVIEW)
        replay = frozen(DATA / "review-replay-0.9.8.json", REPLAY)
        for tag in ("", "-wide", "-mirror", "-off"):
            print(tag or "original", "before", score_review(review, suffix=tag))
            print(tag or "original", "replay", score_review(review, replay, tag))
        raise SystemExit
    if args.score:
        rows = json.loads(args.predictions.read_text()) if args.predictions else None
        print(json.dumps(score_review(json.loads(args.score.read_text()), rows), indent=2))
    else:
        build()
