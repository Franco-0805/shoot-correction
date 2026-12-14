# Shoot Correction

ARC is the working name for a basketball shot comparison app built in SwiftUI. The iPhone target and macOS preview share the same video analysis code.

## Try a session

1. Film one player taking one shot at normal speed (0.5–8 seconds). Use a steady, well-lit side view with an orange ball against a contrasting background. Include the dip and the first few frames of flight.
2. Choose the angle and shooting hand. Import a clip. The white ring shows the estimated ball and the dashed line its recent path. A gap means no tracked point. Toggle the overlay or skeleton to inspect the original pixels.
3. Tap **Ball lift** or **Release** to inspect the estimate. Step through nearby frames, choose **Move here** to correct it or clear it. **Restore estimate** reapplies a suggestion. Changing the shooting hand recomputes estimates while preserving manual edits.
4. Mark the lowest hip position manually to compare lift relative to the dip. Add a reference clip from the same camera angle. In **Compare shots**, scrub both clips by up to 300 ms from the selected event. Each column shows its nearest sampled frame. Timing differences subtract the reference interval from yours.

## What the estimates mean

- Full-body views are processed independently. The hands close-up is for visual review only. Vision estimates body joints. Angular measurements are 2D and shown for side views.
- A local color and shape detector finds orange ball candidates. Motion continuity, projected size and proximity to the selected wrist help select a trajectory. Similar objects, lighting, occlusion, camera movement and non-orange balls can cause errors. This is a heuristic tracker, not a trained basketball model.
- **Lift** estimates the first sustained rise from the dip with nearby wrist observations. **Release** estimates the first sustained separation from the wrist above shoulder height. It does not measure fingertip contact. Verify both automatically placed markers before using a timing difference.
- Sampling is capped at 30 frames per second, about 33 ms apart at best. Differences of a frame or two can reflect sampling or detection error. No validated coaching score is provided.

Analysis runs locally. Session data clears on quit. Use only clips you have permission to use.

## Development

- **iPhone** — Open `ARC.xcodeproj` in Xcode with an iOS SDK. The deployment target is iOS 17. Select an iPhone simulator or configure signing for a device. The bundle ID is a development placeholder. The iOS build has not been verified yet.
- **macOS preview** — Run `./scripts/mac.sh` with Swift 6 and macOS 14 or later, then open `ARC Preview.app`. This creates a locally signed build.
- **Tests** — Run `./scripts/mac.sh test` on macOS. Checks cover geometry, event ordering, offsets, video orientation and missing input. Synthetic rotated clips test blank frames and a moving orange ball with a one-frame occlusion and a stationary distractor. Timing tests inject known joint locations to isolate event detection from Vision. They also exercise manual overrides and synchronized seeking. Accuracy on real shooting footage remains unverified.
- **Web concept** — Open `index.html` for the early interface prototype with simulated data. It does not run the Swift analysis engine.
