"""Audit the 0.9.5 replay and the separate contested-shot challenge."""
import argparse
import json
import os
import subprocess

if __package__:
    from .association import losses, records
    from .holdout import ROOT, prepare, score
    from .independent import DATA, check_sources
    from .quality import audit, frozen
else:
    from association import losses, records
    from holdout import ROOT, prepare, score
    from independent import DATA, check_sources
    from quality import audit, frozen

CHALLENGE = "675c13f97bca2fafcee1bae3ba1981659544875f22f0f50e1e09f604f202258a"
FIRST = "02220ec52b00763e63f396113bf51416b5290faa7af902292bb4d2b88a7ccf90"
REVIEW = "2dbb5adb2286d40242c96adf5516e3c8aaed49bd2a45df8e95ad72ad6875f377"
REPLAY = "722c03981301f750aacc015ba3193fe11a2b84ad072698ae741d0e3b796d06a2"
FRESH = ROOT / ".build/v095/fresh"


def comparison():
    spec, _, prior = records()
    return spec, prior, frozen(DATA / "replay-0.9.5.json", REPLAY)


def challenge():
    spec = frozen(DATA / "challenge.json", CHALLENGE)
    old = records()[0]
    if spec["sources"].keys() & old["sources"].keys():
        raise ValueError("Reused source key")
    check_sources(dict(spec, sources={**old["sources"], **spec["sources"]},
                       cases=old["cases"] + spec["cases"]))
    # Preserve the frozen first-run manifest. Apply the full-court review to
    # the scoring copy, including any future video benchmark manifests.
    actions = json.loads((DATA / "action-review.json").read_text())
    for case in spec["cases"]:
        action = actions.get(case["id"])
        if action == "pass":
            case.update(category="No shot", frames={}, absent=["Ball lift", "Release"], action=action)
        elif action == "layup":
            case.update(category="Layup", action=action)
        elif case["category"] == "Contested":
            raise ValueError("Missing action review for " + case["id"])
    return (spec, frozen(DATA / "challenge-first.json", FIRST),
            frozen(DATA / "challenge-review.json", REVIEW))


def describe(spec, predictions):
    rows = score(spec, predictions)
    controls = [c["id"] for c in spec["cases"] if c["category"] == "No shot"]
    layups = [c["id"] for c in spec["cases"] if c["category"] == "Layup"]
    events = [status for (key, event), (status, _) in rows.items()
              if event == "Release" and key not in controls and key not in layups]
    cues = {}
    for p in predictions:
        if "flightReviewFrame" in p:
            frame = p["flightReviewFrame"]
            if type(frame) is not int or not 0 <= frame < p["frames"]:
                raise ValueError("Invalid review frame")
            cues[p["file"]] = frame
    return {"release": [events.count("within"), len(events)],
            "false alarms": [sum(any(rows[key, e][0] == "false positive"
                                     for e in ("Ball lift", "Release")) for key in controls), len(controls)],
            **({"layup release": [sum(rows[k, "Release"][0] == "within" for k in layups), len(layups)]}
               if layups else {}),
            "navigation only": cues}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--strict", action="store_true", help="Fail on any lost hit from 0.9.4")
    parser.add_argument("--video", action="store_true", help="Re-run the five challenge clips on macOS")
    parser.add_argument("--offline", action="store_true", help="Only use local source files")
    args = parser.parse_args()
    spec, prior, current = comparison()
    for name, rows in [("0.9.4", prior), ("0.9.5", current)]:
        print(name, audit(spec, spec["points"], rows)["metrics"])
    issues = losses(spec, prior, current)
    print("Lost hits", issues)
    test, first, replay = challenge()
    print("First run", describe(test, first))
    print("After navigation change", describe(test, replay))
    if args.video:
        os.chdir(ROOT)
        subprocess.run(["scripts/model.sh", "--check"], check=True)
        labels = prepare(test, args.offline, FRESH)
        output = FRESH / "current.json"
        subprocess.run(["scripts/mac.sh", "test", "--benchmark", labels, output], check=True,
                       env={**os.environ, "LC_ALL": "C", "ARC_TRACK_POINTS": "1"})
        print("Current replay", describe(test, json.loads(output.read_text())))
    if issues and args.strict:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
