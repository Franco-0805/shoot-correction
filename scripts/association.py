"""Compare the 17 clips after development. These replays never qualify a release."""
import argparse
import json

if __package__:
    from .holdout import regressions, score
    from .independent import CACHE, DATA, FIRST, PRACTICE_FIRST, batches
    from .quality import audit, frozen, lost_hits
else:
    from holdout import regressions, score
    from independent import CACHE, DATA, FIRST, PRACTICE_FIRST, batches
    from quality import audit, frozen, lost_hits


REPLAY = "0c575a523dee1505c19756362aed367da70d490ee865116be0f775c91e0e0410"


def records():
    a, b = batches()
    spec = dict(a, cases=a["cases"] + b["cases"], sources={**a["sources"], **b["sources"]},
                points={**a["points"], **b["points"]})
    first = frozen(DATA / "first.json", FIRST) + frozen(DATA / "practice-first.json", PRACTICE_FIRST)
    saved = frozen(DATA / "replay-0.9.4.json", REPLAY)
    return spec, first, saved


def losses(spec, prior, current):
    before = audit(spec, spec["points"], prior)
    after = audit(spec, spec["points"], current)
    issues = regressions(score(spec, prior), score(spec, current))
    issues += lost_hits(before["locations"], after["locations"])
    baseline = {p["file"]: p for p in prior}
    for p in current:
        old = baseline[p["file"]]
        if old["poseFrames"] and not p["poseFrames"]:
            issues.append((p["file"], "lost pose"))
        for event in ("Ball lift", "Release"):
            if event in old["assisted"] and event in p["timesMS"] and event not in p["assisted"]:
                issues.append((p["file"], "missing review flag for " + event))
    return issues


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--replay", action="store_true", help="Compare both local replay files to 0.9.4")
    args = parser.parse_args()
    spec, prior, latest = records()
    if args.replay:
        prior = latest
        latest = (json.loads((CACHE / "replay.json").read_text()) +
                  json.loads((CACHE / "practice-replay.json").read_text()))
    a, b = [audit(spec, spec["points"], p) for p in (prior, latest)]
    for key, (hits, count) in b["metrics"].items():
        if count:
            print(f"{key}: {a['metrics'][key][0]}/{count} -> {hits}/{count}")
    for key, item in b["locations"].items():
        print(key, a["locations"][key]["ball"], "->", item["ball"])
    issues = losses(spec, prior, latest)
    if issues:
        raise SystemExit(f"Regression: {issues}")


if __name__ == "__main__":
    main()
