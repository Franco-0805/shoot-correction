"""Audit the frozen external pilot. Replays never replace the first observation."""
import argparse
import json
import os
import subprocess

if __package__:
    from .holdout import ROOT, VALIDATION, prepare, report, validate
    from .quality import audit, frozen
else:
    from holdout import ROOT, VALIDATION, prepare, report, validate
    from quality import audit, frozen

DATA = ROOT / "Tests/Independent"
CACHE = ROOT / ".build/ind"
PILOT = "57253c90102c0cee24c32e248eebf4b9494ab8a0202237a82864138d5b322624"
FIRST = "ede29d9eb88f75c132d75a2616145c8281f77d3a678709443fe2c8c515312139"


PRACTICE = "48435a7587c89ff5b1b18b8722f091c8a879a3a02766afdfbb7c4478c7289586"
PRACTICE_FIRST = "099d0e515c7c00c2d499eeecea1b9ea7e8c0513a1ed2f794faa1feb63fcc4c33"


def batches():
    pilot = frozen(DATA / "pilot.json", PILOT)
    practice = frozen(DATA / "practice.json", PRACTICE)
    if (pilot["sources"].keys() & practice["sources"].keys()
            or any(pilot[k] != practice[k] for k in ("fps", "toleranceFrames", "commit"))):
        raise ValueError("Conflicting batches")
    check_sources(dict(pilot, sources={**pilot["sources"], **practice["sources"]},
                       cases=pilot["cases"] + practice["cases"]))
    return pilot, practice


def check_sources(spec):
    # Includes the field-test, Holdout and Training hashes and non-overlapping windows.
    validate(spec, exclude_previous=True)
    previous = []
    for name in ("Holdout", "Training", "Validation"):
        path = VALIDATION.parent / name / "manifest.json"
        previous.extend(json.loads(path.read_text())["sources"].values())
    field = (ROOT / "scripts/field-test.sh").read_text()
    urls = set()
    for src in spec["sources"].values():
        if (src["url"] in urls or src["url"] in field or
                any(src["sha256"] == s["sha256"] or src["url"] == s["url"] for s in previous)):
            raise ValueError("Reused recording")
        urls.add(src["url"])


def summarize(spec, predictions, title):
    result = audit(spec, spec["points"], predictions)
    lines = [report(spec, predictions, title), "## Locations near release", "",
             "Each symbol represents one labeled frame. + within tolerance, x outside, - missing.", "",
             "| Clip | Ball | Shoulder |", "| --- | --- | --- |"]
    for name, loc in result["locations"].items():
        lines.append(f"| {name} | `{loc['ball']}` | `{loc['shoulder']}` |")
    lines.append("")
    for key in ("Ball", "Shoulder", "False alarms", "Controls with pose"):
        hits, count = result["metrics"][key]
        lines.append(f"- {key} {hits}/{count}")
    return "\n".join(lines) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--replay", action="store_true", help="Run the current Mac pipeline on video")
    parser.add_argument("--offline", action="store_true", help="Require cached originals for replay")
    parser.add_argument("--practice", action="store_true", help="Select the second practice video batch")
    args = parser.parse_args()
    spec = batches()[int(args.practice)]
    prefix = "practice-" if args.practice else ""
    title = "practice" if args.practice else "external pilot"
    if not args.replay:
        first = frozen(DATA / (prefix + "first.json"), PRACTICE_FIRST if args.practice else FIRST)
        print(summarize(spec, first, "0.9.3 " + title), end="")
        return
    os.chdir(ROOT)
    os.environ["LC_ALL"] = "C"
    subprocess.run(["scripts/model.sh", "--check"], check=True)
    labels = prepare(spec, args.offline, CACHE)
    out = CACHE / (prefix + "replay.json")
    subprocess.run(["scripts/mac.sh", "test", "--benchmark", labels, out],
                   env={**os.environ, "ARC_TRACK_POINTS": "1"}, check=True)
    text = summarize(spec, json.loads(out.read_text()), title + " replay")
    (CACHE / (prefix + "Replay.md")).write_text(text)
    print(text, end="")


if __name__ == "__main__":
    main()
