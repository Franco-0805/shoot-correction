# ARC · 0.9.3 development video set

9 clips · 523 frames with Core ML · ±2 frames at 30 fps

Misses stay in the timing denominator. Errors use detections only. Positive bias means late.
Wrist and ball review shortcuts never count as detections. Unlabeled events are excluded.

| Group | Event | Detected | Within tolerance | MAE (ms) | Bias (ms) | False positives |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Overall | Ball lift | 4/5 | 4/5 | 25.0 | -8.3 | 0/3 |
| Overall | Release | 5/5 | 5/5 | 20.0 | -6.7 | 0/3 |
| Overall | Takeoff | 2/2 | 2/2 | 33.3 | -33.3 | 0/1 |
| Overall | Landing | 1/1 | 1/1 | 33.3 | 33.3 | 0/1 |
| Solo | Ball lift | 2/2 | 2/2 | 16.7 | 16.7 | — |
| Solo | Release | 2/2 | 2/2 | 16.7 | -16.7 | — |
| Solo | Takeoff | 2/2 | 2/2 | 33.3 | -33.3 | — |
| Solo | Landing | 1/1 | 1/1 | 33.3 | 33.3 | — |
| Free throw | Ball lift | 1/1 | 1/1 | 66.7 | -66.7 | — |
| Free throw | Release | 1/1 | 1/1 | 0.0 | 0.0 | — |
| Free throw | Takeoff | — | — | — | — | 0/1 |
| Free throw | Landing | — | — | — | — | 0/1 |
| Warmup | Ball lift | 1/1 | 1/1 | 0.0 | 0.0 | — |
| Warmup | Release | 2/2 | 2/2 | 33.3 | -0.0 | — |
| Cropped | Ball lift | 0/1 | 0/1 | — | — | — |
| No shot | Ball lift | — | — | — | — | 0/3 |
| No shot | Release | — | — | — | — | 0/3 |

## Individual clips

| Clip | Event | Label frame | Result | Error (ms) |
| --- | --- | ---: | --- | ---: |
| side-finish | Ball lift | 27 | within | +33.3 |
| side-finish | Release | 40 | within | -33.3 |
| side-finish | Takeoff | 36 | within | -33.3 |
| side-finish | Landing | 50 | within | +33.3 |
| running-finish | Ball lift | 24 | within | +0.0 |
| running-finish | Release | 36 | within | +0.0 |
| running-finish | Takeoff | 32 | within | -33.3 |
| two-balls | Ball lift | 12 | within | -66.7 |
| two-balls | Release | 33 | within | +0.0 |
| two-balls | Takeoff | absent | clear | — |
| two-balls | Landing | absent | clear | — |
| catch | Ball lift | 31 | within | +0.0 |
| catch | Release | 37 | within | +33.3 |
| screened | Release | 35 | within | -33.3 |
| truncated | Ball lift | 38 | miss | — |
| drive-only | Ball lift | absent | clear | — |
| drive-only | Release | absent | clear | — |
| bring-up | Ball lift | absent | clear | — |
| bring-up | Release | absent | clear | — |
| overhead-pass | Ball lift | absent | clear | — |
| overhead-pass | Release | absent | clear | — |

## Tracking coverage

Counts measure availability only. A missing pose can also prevent a false positive.

| Clip | Frames | Selected pose | Shooting wrist | Ball track | Assisted markers |
| --- | ---: | ---: | ---: | ---: | --- |
| side-finish.mp4 | 66 | 66 | 50 | 20 | Ball lift, Release |
| running-finish.mp4 | 60 | 60 | 58 | 35 | Ball lift, Release |
| two-balls.mp4 | 57 | 38 | 19 | 38 | Ball lift, Release |
| catch.mp4 | 59 | 57 | 53 | 17 | Ball lift, Release |
| screened.mp4 | 58 | 28 | 28 | 12 | Ball lift, Release |
| truncated.mp4 | 67 | 18 | 14 | 23 | — |
| drive-only.mp4 | 53 | 25 | 21 | 33 | — |
| bring-up.mp4 | 55 | 0 | 0 | 8 | — |
| overhead-pass.mp4 | 48 | 48 | 30 | 12 | — |
