"""Audit 0.9 development clips. Replaying these clips never qualifies a release."""
import argparse
import hashlib
import json
import math
from pathlib import Path

if __package__:
    from .holdout import VALIDATION, VALIDATION_SHA, score
else:
    from holdout import VALIDATION, VALIDATION_SHA, score

FOLDER = VALIDATION.parent / "Quality"
POINTS_SHA = "0b37188f3fba32bbf631965089ab4a0ba47a8bbfec17e9d57b7efbb1a840310b"
TARGETS = {"Ball": 95, "Release": 95, "Ball lift": 90, "Takeoff": 90, "Landing": 90}
MAX_FALSE_PERCENT = 3


def frozen(path, checksum):
    data = path.read_bytes()
    if hashlib.sha256(data).hexdigest() != checksum:
        raise ValueError(f"Changed labels in {path}")
    return json.loads(data)


def valid_number(n):
    return type(n) in (int, float) and math.isfinite(n)


def localize(labels, prediction):
    trace = prediction.get("locations")
    if not isinstance(trace, list) or len(trace) != prediction["frames"]:
        raise ValueError("Expected full ARC_TRACK_POINTS=1 output for " + prediction["file"])
    width, height = labels["size"]
    first, step = labels["first"], labels["step"]
    if (any(type(x) is not int or x <= 0 for x in (width, height, step))
            or type(first) is not int or first < 0 or not labels["ball"]
            or len(labels["ball"]) != len(labels["shoulder"])):
        raise ValueError("Invalid annotation grid")
    result = {}
    for name in ("ball", "shoulder"):
        marks = []
        for offset, label in enumerate(labels[name]):
            index = first + step * offset
            if index >= len(trace) or not isinstance(trace[index], dict):
                raise ValueError("Missing frame in trace")
            point = trace[index].get(name)
            if point is not None and (not isinstance(point, list) or len(point) != 2
                                      or not all(valid_number(v) and 0 <= v <= 1 for v in point)):
                raise ValueError("Invalid normalized coordinate")
            if label is None and name == "ball":
                marks.append("F" if point is not None else "_")
                continue
            if (not isinstance(label, list) or len(label) != (3 if name == "ball" else 2)
                    or not all(map(valid_number, label)) or not 0 <= label[0] < width
                    or not 0 <= label[1] < height):
                raise ValueError("Invalid annotation")
            tolerance = label[2] if name == "ball" else 0.075 * height
            if tolerance <= 0:
                raise ValueError("Invalid radius")
            if point is None:
                marks.append("-")
            else:
                error = math.hypot(point[0]*width-label[0], point[1]*height-label[1])
                marks.append("+" if error <= tolerance else "x")
        result[name] = "".join(marks)
    return result


def audit(spec, labels, predictions):
    rows = score(spec, predictions)
    clips = {p["file"]: p for p in predictions}
    if not labels or any(key+".mp4" not in clips for key in labels):
        raise ValueError("Unknown or missing labeled clip")
    detail = {key: localize(grid, clips[key+".mp4"]) for key, grid in labels.items()}
    metrics = {}
    for name in ("ball", "shoulder"):
        marks = "".join(item[name] for item in detail.values())
        metrics[name.title()] = [marks.count("+"), sum(marks.count(c) for c in "+x-")]
        if name == "ball":
            metrics["Offscreen false"] = [marks.count("F"), marks.count("F")+marks.count("_")]
    for event in sorted(TARGETS.keys() - {"Ball"}):
        values = [status for (_, e), (status, _) in rows.items() if e == event
                  and status in ("within", "outside", "miss")]
        metrics[event] = [values.count("within"), len(values)]
    controls = [c["id"] for c in spec["cases"] if c["category"] == "No shot"]
    metrics["False alarms"] = [sum(any(rows[key, e][0] == "false positive"
                                      for e in ("Ball lift", "Release")) for key in controls), len(controls)]
    metrics["Controls with pose"] = [sum(clips[key+".mp4"]["poseFrames"] > 0 for key in controls),
                                     len(controls)]
    return {"metrics": metrics, "locations": detail}


def blockers(metrics):
    problems = []
    for name, target in TARGETS.items():
        hits, total = metrics[name]
        if not total or hits*100 < target*total:
            problems.append(name)
    errors, controls = metrics["False alarms"]
    if not controls or errors*100 > MAX_FALSE_PERCENT*controls:
        problems.append("False alarms")
    if metrics["Controls with pose"][0] != controls:
        problems.append("Missing control poses")
    # This command accepts only the frozen development manifest.
    return problems + ["Independent shots 0/200", "Physical iPhone unverified"]


def lost_hits(baseline, current):
    losses = []
    for key, item in baseline.items():
        for name, prior in item.items():
            marks = current.get(key, {}).get(name, "")
            if len(prior) != len(marks) or any(a in "+_" and a != b for a, b in zip(prior, marks)):
                losses.append((key, name))
    return losses


def recovered_timing(prediction, case, spec):
    """Review navigation alone must never pass the assisted timing check."""
    times = prediction["timesMS"]
    for event in ("Ball lift", "Release"):
        ms = times.get(event)
        if (not valid_number(ms) or event not in prediction["assisted"]
                or abs(ms*spec["fps"]/1000-case["frames"][event]) > spec["toleranceFrames"]+1e-6):
            return False
    return (times["Release"] > times["Ball lift"] and not set(case["absent"]).intersection(times)
            and prediction.get("ballReviewFrame") in range(prediction["frames"]))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("predictions", type=Path)
    parser.add_argument("--check", action="store_true", help="Fail on lost localization hits or new false tracks")
    parser.add_argument("--require-ready", action="store_true", help="Fail if release evidence is incomplete")
    args = parser.parse_args()
    spec = frozen(VALIDATION/"manifest.json", VALIDATION_SHA)
    predictions = json.loads(args.predictions.read_text())
    result = audit(spec, frozen(FOLDER/"points.json", POINTS_SHA), predictions)
    print(json.dumps(result, indent=2, sort_keys=True))
    reasons = blockers(result["metrics"])
    print("Release blocked — " + ", ".join(reasons))
    if args.check:
        case = next(c for c in spec["cases"] if c["id"] == "two-balls")
        shot = next(p for p in predictions if p["file"] == "two-balls.mp4")
        if not recovered_timing(shot, case, spec):
            raise SystemExit("Missing or inaccurate assisted timing for two-balls")
        baseline = json.loads((FOLDER/"results.json").read_text())["0.9.3"]["locations"]
        losses = lost_hits(baseline, result["locations"])
        if losses:
            raise SystemExit(f"Localization regressions {losses}")
    if args.require_ready and reasons:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
