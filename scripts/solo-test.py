"""Recreate solo shot examples, preserving distinct clips and repeated views."""
import argparse
import hashlib
import json
import os
import subprocess
from holdout import ROOT, prepare, validate, score, regressions

MANIFEST = ROOT / "Tests/Training/manifest.json"
FROZEN = "31f30f6923792c17dfd844d3a2ef853c690d1f8901d4f3a75ff94e411bfaaf81"


# A source is scored once per framing. Do not pool the two framings.
def load_specs():
    if hashlib.sha256(MANIFEST.read_bytes()).hexdigest() != FROZEN:
        raise ValueError("Frozen solo labels changed. Start a separately versioned dataset.")
    specs = []
    for wide in [False, True]:
        spec = json.loads(MANIFEST.read_text())
        if wide:
            for c in spec["cases"]:
                c["crop"] = "1920:1080:0:0"
                c["id"] += "-wide"
        validate(spec)
        specs.append(spec)
    return specs


def score_views(specs, predictions):
    rows = {}
    for spec, wide in zip(specs, [False, True]):
        subset = [p for p in predictions if p["file"].endswith("-wide.mp4") == wide]
        rows.update(score(spec, subset))
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--offline", action="store_true")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--prepare-only", action="store_true")
    mode.add_argument("--check", action="store_true")
    args = parser.parse_args()
    os.chdir(ROOT)
    os.environ["LC_ALL"] = "C"
    specs = load_specs()
    folder = ROOT / ".build/v08"
    labels = []
    for spec in specs:
        path = prepare(spec, args.offline, folder)
        labels.extend(json.loads(path.read_text()))
    source = folder / "solo-cases.json"
    source.write_text(json.dumps(labels, indent=2))
    if args.prepare_only:
        return
    subprocess.run(["scripts/model.sh", "--check"], check=True)
    result = folder / "solo-result.json"
    subprocess.run(["scripts/mac.sh", "test", "--benchmark", source, result], check=True)
    scores = score_views(specs, json.loads(result.read_text()))
    for key, (status, delta) in scores.items():
        print(*key, status, "—" if delta is None else f"{delta:+.1f} ms")
    if args.check:
        baseline = json.loads((ROOT / "Tests/Training/solo.json").read_text())
        old = score_views(specs, baseline)
        failures = regressions(old, scores)
        if failures:
            raise SystemExit(f"Regressions: {failures}")


if __name__ == "__main__":
    main()
