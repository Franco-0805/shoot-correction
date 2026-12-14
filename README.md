# Shoot Correction · ARC 0.3

An on-device SwiftUI shot review tool for iPhone with a macOS preview. Import a single shot and a reference, inspect a ball trajectory, and compare synchronized frames across 12 editable landmarks.

## Build

From the project root, fetch the model once before building either target.

```sh
./scripts/model.sh
./scripts/mac.sh
./scripts/mac.sh test
```

- **Model** — The first command fetches [YOLOv3Int8LUT from Apple](https://developer.apple.com/machine-learning/models/) (62.2 MB) and verifies SHA-256. The weights are excluded from Git. The app compiles the local model on first use, with no runtime download. If the model is missing or inference fails, the affected frames use color and motion only. Check **Core ML + motion** above the tracking controls. See [model notes](Models/README.md).
- **Mac** — Use Swift 6 and macOS 14 or newer. Open the locally signed `ARC Preview.app` after building. Quit an older preview before launching the new one.
- **iPhone** — After fetching the model, open `ARC.xcodeproj` in Xcode, select the ARC scheme, then use an iPhone simulator or configure signing for a device. The iOS 17 target has a placeholder bundle ID. The iOS build and device performance are unverified.
- **Web** — `index.html` is the original interface concept with simulated results. It does not run the Swift engine.

## Review a shot

1. Film a normal-speed clip (0.5–8 s) from a fixed position. Include one player, a brief steady hold, the ball, both feet and the landing. Start with a well-lit side view. Full-body clips are analyzed independently. The hands close-up is for visual review.
2. Choose camera angle and shooting hand. Import the clip. A white ring and dashed trail show the estimated ball position and recent motion. Missing detections leave gaps. The overlay can be hidden.
3. Tap any marker on **Shot timeline** to jump to that sampled frame. Events appear in observed time order. Scrub or step through nearby frames and use **Move here** to correct an estimate. Use **Unmarked events** to select missing landmarks and **Restore estimate** to reapply a suggestion. Switching the shooting hand recalculates estimates and preserves manual edits.
4. Import a reference from the same angle. In **Compare shots**, select an event and scrub both clips up to 300 ms before or after it. Each column shows the nearest available frame and actual offset. Timing differences subtract the reference interval from yours.

## How to read the estimates

The detector combines general-purpose COCO sports-ball boxes with orange, round image regions. Motion continuity, projected size and proximity to the shooting wrist help select one trajectory. Different types of balls, other people, similar objects, occlusion and camera movement can confuse it. Vision estimates 2D joint positions. Projected angles are displayed only for side views.

| Landmark | Evidence used |
| --- | --- |
| Preparation | Stable ball near the wrist and steady hips before the motion |
| Dip starts | Sustained hip descent |
| Low point | Hip reversal between descent and rise |
| Ball lift | Sustained upward ball travel with wrist proximity |
| Leg drive | Renewed hip rise after the low point |
| Set point | High held ball with a bent arm just before extension |
| Arm extension | Increasing projected elbow angle |
| Takeoff | Both ankles rise above their pre-jump baselines |
| Release | Increasing separation between ball and wrist above shoulder level |
| Follow-through | Elevated wrist and extended elbow across consecutive frames |
| Jump apex | Highest observed airborne hip position with evidence of descent |
| Landing | Ankle returns to its baseline after flight |

Lift can precede the hip low point. Release can precede or follow the apex. A grounded shot has no flight events. Estimates need visible evidence and can be absent even for valid shots. They do not measure fingertip contact, foot contact or force. Sampling is capped at 30 frames/s (about 33 ms between samples at best). Small timing differences may reflect sampling or pose errors.

Session data clears on quit. Use clips you have permission to use. No videos are uploaded for inference.

## Validation

`./scripts/mac.sh test` runs synthetic full-body joint and ball tracks for left- and right-handed shots, checks partial and grounded shots, manual overrides, frame synchronization and a rotated video with a moving ball, occlusion and a stationary distractor. With the model present it also exercises Core ML on decoded frames. The video tests require access to macOS video services.

For an optional recognition and grayscale motion check, save the original [Wikimedia Commons Basketball.png](https://commons.wikimedia.org/wiki/File:Basketball.png) outside Git and run:

```sh
ARC_TEST_IMAGE=/path/to/Basketball.png ./scripts/mac.sh test
```

The positive fixture and synthetic tracks test detection and timing separately. Accuracy on real shooting footage has not yet been measured.
