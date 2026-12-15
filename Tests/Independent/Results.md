# ARC · 0.9.3 external pilot video set

12 clips · 766 frames with Core ML · ±2 frames at 30 fps

Misses stay in the timing denominator. Errors use detections only. Positive bias means late.
Wrist and ball review shortcuts never count as detections. Unlabeled events are excluded.

| Group | Event | Detected | Within tolerance | MAE (ms) | Bias (ms) | False positives |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Overall | Ball lift | 1/5 | 1/5 | 33.3 | 33.3 | 0/4 |
| Overall | Takeoff | 0/1 | 0/1 | — | — | — |
| Overall | Release | 1/5 | 1/5 | 33.3 | 33.3 | 0/4 |
| Outdoor | Ball lift | 1/1 | 1/1 | 33.3 | 33.3 | — |
| Outdoor | Takeoff | 0/1 | 0/1 | — | — | — |
| Outdoor | Release | 1/1 | 1/1 | 33.3 | 33.3 | — |
| Warm-up | Ball lift | 0/4 | 0/4 | — | — | — |
| Warm-up | Release | 0/4 | 0/4 | — | — | — |
| No shot | Ball lift | — | — | — | — | 0/4 |
| No shot | Release | — | — | — | — | 0/4 |

## Individual clips

| Clip | Event | Label frame | Result | Error (ms) |
| --- | --- | ---: | --- | ---: |
| outdoor | Ball lift | 24 | within | +33.3 |
| outdoor | Takeoff | 39 | miss | — |
| outdoor | Release | 41 | within | +33.3 |
| warm-1 | Ball lift | 28 | miss | — |
| warm-2 | Release | 34 | miss | — |
| warm-3 | Release | 38 | miss | — |
| warm-4 | Ball lift | 23 | miss | — |
| warm-5 | Ball lift | 25 | miss | — |
| warm-5 | Release | 41 | miss | — |
| warm-6 | Release | 36 | miss | — |
| warm-7 | Ball lift | 25 | miss | — |
| chest-pass | Ball lift | absent | clear | — |
| chest-pass | Release | absent | clear | — |
| dribble-a | Ball lift | absent | clear | — |
| dribble-a | Release | absent | clear | — |
| dribble-b | Ball lift | absent | clear | — |
| dribble-b | Release | absent | clear | — |
| dribble-c | Ball lift | absent | clear | — |
| dribble-c | Release | absent | clear | — |

## Tracking coverage

Counts measure availability only. A missing pose can also prevent a false positive.

| Clip | Frames | Selected pose | Shooting wrist | Ball track | Assisted markers |
| --- | ---: | ---: | ---: | ---: | --- |
| outdoor.mp4 | 70 | 70 | 45 | 42 | Ball lift, Release |
| warm-1.mp4 | 68 | 62 | 56 | 37 | — |
| warm-2.mp4 | 56 | 27 | 19 | 20 | — |
| warm-3.mp4 | 62 | 50 | 8 | 11 | — |
| warm-4.mp4 | 62 | 32 | 11 | 23 | — |
| warm-5.mp4 | 62 | 33 | 25 | 25 | — |
| warm-6.mp4 | 54 | 42 | 19 | 33 | — |
| warm-7.mp4 | 66 | 32 | 16 | 12 | — |
| chest-pass.mp4 | 38 | 0 | 0 | 13 | — |
| dribble-a.mp4 | 84 | 84 | 39 | 41 | — |
| dribble-b.mp4 | 72 | 72 | 64 | 64 | — |
| dribble-c.mp4 | 72 | 72 | 48 | 25 | — |

## Locations near release

Each symbol represents one labeled frame. + within tolerance, x outside, - missing.

| Clip | Ball | Shoulder |
| --- | --- | --- |
| outdoor | `-+++++` | `++++++` |
| warm-2 | `------` | `x-xxxx` |
| warm-3 | `------` | `++xxxx` |
| warm-5 | `xxxx-x` | `++++++` |
| warm-6 | `xxx-` | `xxxx` |

- Ball 5/28
- Shoulder 14/28
- False alarms 0/4
- Controls with pose 3/4
