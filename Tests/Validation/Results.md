# ARC · 0.9 video set

9 clips · 523 frames with Core ML · ±2 frames at 30 fps

Misses stay in the timing denominator. Errors use detections only. Positive bias means late.
Wrist review shortcuts never count as detections. Unlabeled events are excluded.

| Group | Event | Detected | Within tolerance | MAE (ms) | Bias (ms) | False positives |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Overall | Ball lift | 3/5 | 0/5 | 233.3 | 55.6 | 0/3 |
| Overall | Release | 1/5 | 1/5 | 33.3 | 33.3 | 0/3 |
| Overall | Takeoff | 0/2 | 0/2 | — | — | 0/1 |
| Overall | Landing | 0/1 | 0/1 | — | — | 0/1 |
| Solo | Ball lift | 2/2 | 0/2 | 216.7 | 216.7 | — |
| Solo | Release | 0/2 | 0/2 | — | — | — |
| Solo | Takeoff | 0/2 | 0/2 | — | — | — |
| Solo | Landing | 0/1 | 0/1 | — | — | — |
| Free throw | Ball lift | 0/1 | 0/1 | — | — | — |
| Free throw | Release | 0/1 | 0/1 | — | — | — |
| Free throw | Takeoff | — | — | — | — | 0/1 |
| Free throw | Landing | — | — | — | — | 0/1 |
| Warmup | Ball lift | 1/1 | 0/1 | 266.7 | -266.7 | — |
| Warmup | Release | 1/2 | 1/2 | 33.3 | 33.3 | — |
| Cropped | Ball lift | 0/1 | 0/1 | — | — | — |
| No shot | Ball lift | — | — | — | — | 0/3 |
| No shot | Release | — | — | — | — | 0/3 |

## Individual clips

| Clip | Event | Label frame | Result | Error (ms) |
| --- | --- | ---: | --- | ---: |
| side-finish | Ball lift | 27 | outside | +200.0 |
| side-finish | Release | 40 | miss | — |
| side-finish | Takeoff | 36 | miss | — |
| side-finish | Landing | 50 | miss | — |
| running-finish | Ball lift | 24 | outside | +233.3 |
| running-finish | Release | 36 | miss | — |
| running-finish | Takeoff | 32 | miss | — |
| two-balls | Ball lift | 12 | miss | — |
| two-balls | Release | 33 | miss | — |
| two-balls | Takeoff | absent | clear | — |
| two-balls | Landing | absent | clear | — |
| catch | Ball lift | 31 | outside | -266.7 |
| catch | Release | 37 | within | +33.3 |
| screened | Release | 35 | miss | — |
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
| side-finish.mp4 | 66 | 66 | 50 | 7 | — |
| running-finish.mp4 | 60 | 60 | 58 | 13 | — |
| two-balls.mp4 | 57 | 51 | 27 | 37 | — |
| catch.mp4 | 59 | 57 | 53 | 37 | Ball lift, Release |
| screened.mp4 | 58 | 53 | 27 | 12 | — |
| truncated.mp4 | 67 | 18 | 14 | 23 | — |
| drive-only.mp4 | 53 | 25 | 21 | 33 | — |
| bring-up.mp4 | 55 | 0 | 0 | 8 | — |
| overhead-pass.mp4 | 48 | 48 | 30 | 12 | — |
