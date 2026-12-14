# Shoot Correction

ARC is the working name for a basketball shot comparison app built in SwiftUI. The iPhone target and macOS preview share the same video analysis code.

## Try a session

1. Select a camera angle and the player's shooting hand. Import a normal-speed video of one shot (0.5–8 seconds).
2. Scrub the sampled frames or play at half speed. Check the joint overlay before reading side-view elbow and knee angles.
3. Mark the lowest hip position, start of ball lift and release. Lift can happen before or after the low point.
4. Add a reference clip from the same angle, mark the same events and choose **Compare shots**. The timing difference is your interval minus the reference interval.

The four full-body views are independent recordings. The hands view supports visual review only. Vision estimates 2D joint positions. Timing uses manual markers at up to 20 samples per second. Small differences can reflect sampling error. There is no automatic ball tracking or validated coaching score yet.

Analysis runs locally. Session data clears on quit. Use only clips you have permission to use.

## Development

- **iPhone** — Open `ARC.xcodeproj` in Xcode with an iOS SDK. The deployment target is iOS 17. Select an iPhone simulator or configure signing for a device. The bundle ID is a development placeholder. The iOS build has not been verified yet.
- **macOS preview** — Run `./scripts/mac.sh` with Swift 6 and macOS 14 or later, then open `ARC Preview.app`. This creates a locally signed build.
- **Tests** — Run `./scripts/mac.sh test` on macOS. Checks cover geometry, event ordering, offsets, video orientation and missing input. The video test uses a synthetic blank clip. Accuracy on real shooting footage remains unverified.
- **Web concept** — Open `index.html` for the early interface prototype with simulated data. It does not run the Swift analysis engine.
