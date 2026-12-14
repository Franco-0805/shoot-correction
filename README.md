# Shoot Correction · ARC 0.9.3

**Basketball shot review for iPhone · 篮球投篮动作复盘**

Did you start lifting the ball earlier this time, or did you shorten the motion from set point to release? ARC helps players and coaches answer that question with video. Import one attempt, check the estimated release frame, then line it up with a shot you want to repeat. Analysis runs on your device.

| 1 · Shot studio | 2 · Release review | 3 · Shot report |
| :---: | :---: | :---: |
| ![Choose a shot type, camera position and shooting hand](docs/images/home.png) | ![Jump shot at release with the tracked ball and editable timeline](docs/images/review.png) | ![Report showing wrist and hip speed peaks and timing intervals](docs/images/report.png) |

*macOS preview. Jump shot footage from [Erčulj & Štrumbelj, S1 Video](https://doi.org/10.1371/journal.pone.0128885.s001) under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), reframed and converted to 30 fps with tracking overlays added.*

### What changed between shots?

- **Check the release.** Follow the ball trail and step through the frames where the ball leaves your hand. You can correct any of 12 landmarks, from preparation to landing.
- **Compare the same moment.** Align two clips at release and scrub backward together to see where their timing starts to differ. A side view also lets you compare knee, hip and elbow angles.
- **Look for a pattern.** Save several attempts as a local reference profile. The report highlights up to two differences to review and takes you back to the relevant frames.

In the example above, the ball starts rising **133 ms before** the hips reach their lowest point. It takes **433 ms** to go from lift to release. To see whether that overlap is typical for you, compare another attempt filmed from the same angle. These numbers describe one shot, not a target rhythm.

### 中文介绍

ARC 帮助球员和教练逐帧复盘投篮。用手机固定机位拍下一次完整投篮，导入后就能查看篮球轨迹和动作时间线。分析在设备本地完成，只有一段视频也能生成报告。

比如上图这次跳投，球员在身体降到最低点前约 **133 毫秒** 就开始举球，从举球到出手用了 **433 毫秒**。想知道自己这次出手为什么更快，可以选一段同角度、同类型的投篮，以出手帧为准同步往回看，找出节奏从哪一步开始变化。自动标记可以逐帧修正，也可以保存多次投篮的测量结果，看看哪些差异反复出现。

**Start here** · [Build for iPhone or Mac](#build) · [Review your first shot](#review-a-shot) · [Read the report](#shot-report-and-local-player-profiles) · [Validation](#validation)

## Build

From the project root, fetch the model once before building either target.

```sh
./scripts/model.sh
./scripts/mac.sh
./scripts/mac.sh test
```

- **Model** — The first command fetches [YOLOv3Int8LUT from Apple](https://developer.apple.com/machine-learning/models/) (62.2 MB) and verifies SHA-256. The weights are excluded from Git. The app compiles the local model on first use, with no runtime download. If the model is missing or inference fails, the affected frames use color and motion only. Check **Core ML + motion** above the tracking controls. See [model notes](Models/README.md).
- **Mac** — Use Swift 6 and macOS 14 or newer. Open the locally signed `ARC Preview.app` after building. Quit an older preview before launching the new one.
- **iPhone** — After fetching the model, open `ARC.xcodeproj` in Xcode, select the ARC scheme, then use an iPhone simulator or configure signing for a device. The iOS 17 target has a placeholder bundle ID. The iPhone 16 simulator on this Mac (iOS 18.4) returned Vision error 9 for body pose detection. [Debug preview instructions](Tests/Training/README.md) cover replaying raw Mac poses in Simulator. Physical-device performance is unverified.
- **Web** — `index.html` is the original interface concept with simulated results. It does not run the Swift engine.

## Review a shot

1. Film a normal-speed clip (0.5–8 s) from a fixed position. Include one player, a brief steady hold, the ball, both feet and the landing. Start with a well-lit side view. Full-body clips are analyzed independently. The hands close-up is for visual review.
2. Select a shot type (form shot, free throw, three-pointer, catch & shoot or pull-up), camera angle and shooting hand. Choose **Three-pointer** for both attempts to keep them separate from other profiles. The app does not detect the three-point line. Each type and view has its own clip slots. Import the clip. A white ring and dashed trail show the estimated ball position and recent motion. Missing detections leave gaps. The overlay can be hidden.
3. Tap any marker on **Shot timeline** to jump to that sampled frame. Events appear in observed time order. Scrub or step through nearby frames and use **Mark here** to confirm or correct an estimate. Use **Move here** to change a manual marker. Use **Unmarked events** to select missing landmarks and **Restore estimate** to reapply a suggestion. If a marker is missing, **Review wrist motion** may offer navigation shortcuts. Verify the player and ball before using **Mark here**. Passes and pump fakes can also trigger these shortcuts. Switching the shooting hand recalculates estimates and preserves manual edits.
4. Import a reference from the same angle. In **Compare shots**, select an event and scrub both clips up to 300 ms before or after it. Each column shows the nearest available frame and actual offset. Timing differences subtract the reference interval from yours.

## How to read the estimates

The detector combines general-purpose COCO sports-ball boxes with orange, round image regions. A constant-velocity Kalman filter helps link observations using their timestamps. Predictions alone never create a ball observation. If the first pass cannot establish a lift-to-release interval of at least 250 ms, a small basketball classifier searches near the hands and above them. It compares image patches with nearby frames to reduce confusion with stationary objects. Different types of balls, other people, similar objects, occlusion and camera movement can confuse it. Vision estimates 2D joint positions. Projected angles are displayed only for side views.

In side views, if a wrist is hidden, ARC may search above a shoulder seen in the last 200 ms. A secondary timing check uses recent possession, an upward trajectory and increasing separation from the same visible wrist across adjacent frames. Either wrist can support this check. Angles still use only the selected shooting side. These estimates require timeline review.

For a ball leaving near the upper edge, the supplemental pass can trace a short rising flight back to a visible hold. It requires repeated hand proximity and at least two observations from color or Core ML during possession. A descending pass followed by a catch and rise can replace an early lift estimate. After release, a short motion forecast helps match visible detections. These assisted markers still require review.

When multiple people appear, ARC tracks shoulders and hips across frames even if the ball disappears. It ranks tracks by visibility, possession and overhead motion. Ambiguous matches can leave gaps. Crossings, passes and multiple balls can still cause a switch. Review the selected frames before drawing conclusions.

If both lift and release are missing with multiple players in view, ARC looks for repeated two-hand possession. A second Vision pass isolates the original torso in a padded crop and rejects ambiguous matches. Either raised wrist may support an assisted release, but the same wrist must show proximity and growing separation. Missing observations remain gaps. Check the fingertips and use **Mark here** to confirm or correct the estimate. If separation remains unclear, **Inspect rising ball** jumps to the climb for manual review. The shortcut never sets a release.

When a release is visible but a landing is missing, ARC can retry an ankle detection near the current torso. During a gather without a clear hip dip, consistent shoe edges can delay an ankle-based takeoff estimate until both shoes rise. A sustained descent past the initial ground height can delay the landing estimate. Shadows, low contrast, camera motion and foreshortening still require manual review.

| Landmark | Evidence used |
| --- | --- |
| Preparation | Stable ball near the wrist and steady hips before the motion |
| Dip starts | Sustained hip descent |
| Low point | Hip reversal between descent and rise |
| Ball lift | Sustained upward ball travel with wrist proximity |
| Leg drive | Renewed hip rise after the low point |
| Set point | High held ball with a bent arm just before extension |
| Arm extension | Increasing projected elbow angle |
| Takeoff | Both ankles rise above their pre-jump baselines, with a shoe-edge check when available |
| Release | Growing ball-to-wrist separation above the shoulder. A fallback uses the end of the upward reach with recent possession and two rising ball observations |
| Follow-through | Elevated wrist and extended elbow across consecutive frames |
| Jump apex | Highest observed airborne hip position with evidence of descent |
| Landing | Ankle returns toward its baseline, accounting for continued descent on a running shot |

Lift can precede the hip low point. Release can precede or follow the apex. A grounded shot has no flight events. Estimates need visible evidence and can be absent even for valid shots. They do not measure fingertip contact, foot contact or force. Sampling is capped at 30 frames/s (about 33 ms between samples at best). Small timing differences may reflect sampling or pose errors.

## Shot report and local player profiles

1. Import your shot under **My shot**. Choose **View shot report** for measurements even without a reference. Review automatic markers in the studio and reopen the report after edits.
2. Under **Reference**, import another clip of the same shot type and view. **Save as reference** stores a named snapshot of the measurements from either clip. Use the same name, hand, type and view to add another sample to the profile. There are no preloaded NBA profiles.
3. Return to **My shot** and select the current reference or a saved profile in the report. Comparisons require the same shot type and camera position. The current clip is excluded from its own target. Reimports with identical sampled JPEG bytes and timestamps have the same ID. Re-encoding or trimming may change that ID.
4. Save your own attempts under one profile name. Select a different target in **Compare with**, then select your own profile under **My other shots**. The latter is optional. Only the same hand, type and view are eligible for history. Overlapping clip IDs are excluded. Select the right person explicitly. ARC cannot verify identity.
5. Tap a **Review first** item to inspect the frame. The report prioritizes recurring differences over single attempts and ranks by distance relative to the review band, rounded to tenths. At most two items appear. Items sharing a marker cannot occupy both slots. All available raw measurements remain visible.

The report supports six timing intervals (dip duration, lift relative to hip low point, lift to release, set to release, arm extension relative to leg drive, release relative to jump apex), four side-view angles (knee and hip at low point, elbow at set and release), and two ball heights at set and release. Ball height is 100 times vertical distance above the shooting shoulder divided by projected shoulder-to-hip length, correcting horizontal coordinates for frame aspect ratio. This compensates for uniform zoom, not perspective or individual limb proportions.

### Movement sequence

The report estimates when each visible motion reaches peak speed between the hip low point and release. Tap a peak to inspect the frame. Front and back views support hip rise and wrist rise relative to the shoulder. Side views also support knee opening, upper arm raise and elbow opening. These are projected 2D motions. They cannot establish force transfer or wrist flexion.

The analysis requires at least seven frames spanning 180–1800 ms, no gap above 100 ms and at least 80% coverage for each reported motion. Flat, split or poorly resolved peaks can be omitted. A signed gap is the second peak time minus the first. The reference median uses pairs from the same attempt scaled to your low-point-to-release duration. Older profiles without peak data still load.

### How review priorities work

- Each target is the median of the usable reference values. The half-band is the largest of twice their median absolute deviation, a floor (8° for angles, 12 torso percentage points for heights, 50 ms for timing), and the sum of local and median reference sensitivities.
- For timing, sensitivity sums a half-sample at each endpoint using actual timestamps. For geometry it uses the largest change to an adjacent frame. Missing neighbors, more than 100 ms to an adjacent sample or isolated spikes (>16° or >24 torso percentage points on both sides) leave the metric descriptive only. Older 0.4 snapshots without sensitivity estimates still load. Rebuild their profiles from original clips for repeated-shot analysis.
- If overall dip-to-release time differs beyond the band, compare each eligible interval as a fraction of its own shot duration. Multiply the reference median fraction by the current duration. If this explains the difference or reverses its direction, withhold that cue. This requires a complete timed span of at least 250 ms and excludes release relative to the jump apex.
- A repeated difference needs at least three distinct usable shots and at least 75% of usable shots outside their individual bands in the same direction, including the current shot. For those with pace adjustments, the direction must persist beyond the band after adjustment. Specific coaching prompts also require at least three eligible reference shots. An isolated difference prompts frame review only. These thresholds are engineering heuristics, not validated coaching or medical standards.

Clips and markers clear on quit. Named profiles persist in Application Support under `ARC-ShotStudio/profiles-v1.json`. This file contains the profile name, type, camera position, hand, content IDs and numeric readings with sampling and marker metadata. It contains no video, images or source paths. **Library** can delete an entire profile. Use clips you have permission to use. No videos are uploaded for inference.

**Assisted estimates** appear when a timing marker relies on supplemental ball tracking. Check the frame on the timeline and tap **Mark here** to confirm or correct it. If release is missing or an assisted marker is unconfirmed, automatic readings are descriptive only. ARC also pauses movement sequence analysis and pace adjustment until the timing is reviewed.

## Validation

`./scripts/mac.sh test` runs synthetic full-body joint and ball tracks for left- and right-handed shots, checks partial and grounded shots, manual overrides, frame synchronization and a rotated video with a moving ball, occlusion and a stationary distractor. It checks all twelve report metrics, scaling invariance, comparison exclusions, duplicate imports, local persistence, deletion and corrupt-file protection. With the model present it also exercises Core ML on decoded frames. The video tests require access to macOS video services.

For an optional recognition and grayscale motion check, save the original [Wikimedia Commons Basketball.png](https://commons.wikimedia.org/wiki/File:Basketball.png) outside Git and run:

```sh
ARC_TEST_IMAGE=/path/to/Basketball.png ./scripts/mac.sh test
```

### Real footage regression

With the model installed, run the following on macOS with FFmpeg (libx264) on PATH or set `FFMPEG` to its executable. The first run downloads two checksum-verified public clips. See the [field report and credits](Tests/FieldReport.md) for labels, error limits and known issues. Both attempts were used for development.

```sh
./scripts/field-test.sh
ARC_TEST_CLIPS=1 ./scripts/mac.sh
```

The first command tests the free throw, jump shot and a crop of the same free throw. Use `--prepare-only` to prepare the clips without scoring. The second copies both main samples into the local Mac preview. Open **My shot → Try real footage** in an empty session. The samples remain in that preview bundle across rebuilds. They are excluded from Git and the iOS target.

### Frozen video evaluation

Run `python3 scripts/holdout.py --check` with Python 3.9+, FFmpeg and the model installed. This verifies the source files, recreates eight clips, runs the Swift pipeline, and writes per-event and per-shot results under `.build/v07`. See the [0.7 findings and sources](Tests/Holdout/README.md). Version 0.9 detected 6/6 releases in this development set, including the previously missed side-view free throw and mid-range shot. Wrist navigation is excluded from scoring. After preparing both sets of samples, rebuild with `ARC_TEST_CLIPS=1 ./scripts/mac.sh` to include a three-point example in the local Mac preview.

Run `python3 scripts/solo-test.py --check` for four solo attempts, each tested with two framings. [0.8 measurements, source credits and training instructions](Tests/Training/README.md) detail the remaining errors and which clips were used for tuning. Both evaluation scripts support `--offline` after the first download. Run `python3 -B -m unittest discover -s Tests/Holdout -v` to check scoring and regression detection without video decoding.

Run `python3 scripts/holdout.py --dataset 0.9 --check` for nine more clips from six distinct source files. In the [0.9 evaluation](Tests/Validation/README.md), both 0.8 and 0.9 detected only one of five labeled releases. None of the five labeled lifts were within two frames. A passing regression check preserves prior results alongside these known misses.

Versions 0.9.1 through 0.9.3 reuse those nine clips for development. The [timing and localization audit](Tests/Quality/README.md) includes misses, off-target ball tracks, and a shoulder-position check. To run both event and position regression checks on macOS, use

```sh
ARC_TRACK_POINTS=1 python3 -B scripts/holdout.py --dataset 0.9 --check
python3 -B scripts/quality.py .build/v09/predictions.json --check
python3 -B scripts/possession-test.py --check
```

The last command shifts and mirrors the same two-ball clip. The [0.9.3 report](Tests/Quality/Recovery.md) separates these variants from the original recordings. The development set cannot qualify a 1.0 release. The separate `--require-ready` check reports missing evidence and exits nonzero.

### Evaluating independently labeled clips

Save a JSON manifest next to local test videos, outside the repository. Enter actual source-video times in milliseconds. The example below illustrates the format only.

```json
[
  {
    "file": "standing.mov",
    "view": "Right",
    "hand": "Right",
    "timesMS": {"Low point": 800, "Ball lift": 833, "Release": 1233},
    "absent": ["Takeoff", "Jump apex", "Landing"]
  }
]
```

Run `./scripts/mac.sh test --benchmark /path/to/labels.json`. Append a separate output JSON path to export predictions. Use the exact event names from `Moment` in `ARC/Motion.swift`. Leave occluded or unannotated events out of both fields. Mark only known negatives as absent. Duplicate movies are rejected. The summary reports hits versus expected labels, mean absolute error and signed bias (positive means late) among detected events, and false positives versus known negatives. A hit means the event was returned, regardless of timing error. Check coverage and timing together. Keep evaluation players separate from clips used to adjust thresholds.
