"""Compare fixed-frame side-view joint angles with approximate image landmarks."""
import argparse
import hashlib
import json
import math
import statistics
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FIXTURES = ROOT / "Tests/Angles"
LABEL_HASH = "ba318d23c7ce73cf8a1b4172dfc7bae9931a84c6de93ca5923cdd5a080e4898f"
TRIPLES = {"Elbow": (0, 1, 2), "Shoulder": (3, 0, 1), "Hip": (0, 3, 4), "Knee": (3, 4, 5)}


def interior(a, b, c):
    if None in (a, b, c):
        return None
    x, y, z = math.dist(a, b), math.dist(c, b), math.dist(a, c)
    if not x or not y:
        raise ValueError("Coincident reference joints")
    # Independent check of the Swift cross/dot implementation.
    cosine = (x*x + y*y - z*z) / (2*x*y)
    return math.degrees(math.acos(max(-1, min(1, cosine))))


def labels():
    blob = (FIXTURES / "landmarks.json").read_bytes()
    if hashlib.sha256(blob).hexdigest() != LABEL_HASH:
        raise ValueError("Landmarks changed. Version the new review separately.")
    return json.loads(blob)["clips"]


def score(rows):
    cases = labels()
    if set(rows) != {c["file"] for c in cases}:
        raise ValueError("Wrong clip set")
    results = []
    for case in cases:
        name = case["file"]
        if set(rows[name]) != set(case["frames"]):
            raise ValueError("Wrong frames in " + name)
        for frame, points in case["frames"].items():
            values = rows[name][frame]
            if set(values) != {"raw", "current"}:
                raise ValueError("Missing output")
            for angles in values.values():
                if not angles.keys() <= TRIPLES.keys() or any(
                        type(v) not in (float, int) or not 0 <= v <= 180 for v in angles.values()):
                    raise ValueError("Invalid angle")
            for joint, triple in TRIPLES.items():
                target = interior(*(points[j] for j in triple))
                if target is None:
                    continue
                result = dict(clip=name, frame=frame, group=case["set"], joint=joint, target=target)
                for version in ("raw", "current"):
                    observed = values[version].get(joint)
                    result[version] = None if observed is None else observed - target
                results.append(result)
    return results


def describe(rows):
    paired = [item for item in rows if item["raw"] is not None and item["current"] is not None]
    report = {"labeled": len(rows), "paired": len(paired)}
    for version in ("raw", "current"):
        errors = [abs(item[version]) for item in paired]
        report[version] = {
            "measured": sum(item[version] is not None for item in rows),
            "paired_mae": round(statistics.mean(errors), 2) if errors else None,
            "paired_max": round(max(errors), 2) if errors else None,
            "within_10": sum(item[version] is not None and abs(item[version]) <= 10 for item in rows),
        }
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("results", type=Path, nargs="?", default=FIXTURES / "results.json")
    args = parser.parse_args()
    measured = score(json.loads(args.results.read_text()))
    print("Overall", describe(measured))
    for field in ["group", "clip", "joint"]:
        for key in sorted({r[field] for r in measured}):
            print(key, describe([r for r in measured if r[field] == key]))
