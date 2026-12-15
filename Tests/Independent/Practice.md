# ARC · 0.9.3 practice video set

5 clips · 384 frames with Core ML · ±2 frames at 30 fps

Misses stay in the timing denominator. Errors use detections only. Positive bias means late.
Wrist and ball review shortcuts never count as detections. Unlabeled events are excluded.

| Group | Event | Detected | Within tolerance | MAE (ms) | Bias (ms) | False positives |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Overall | Ball lift | 0/2 | 0/2 | — | — | 0/1 |
| Overall | Release | 0/3 | 0/3 | — | — | 0/1 |
| Practice | Ball lift | 0/2 | 0/2 | — | — | — |
| Practice | Release | 0/1 | 0/1 | — | — | — |
| Severe occlusion | Release | 0/2 | 0/2 | — | — | — |
| No shot | Ball lift | — | — | — | — | 0/1 |
| No shot | Release | — | — | — | — | 0/1 |

## Individual clips

| Clip | Event | Label frame | Result | Error (ms) |
| --- | --- | ---: | --- | ---: |
| gym-front | Ball lift | 29 | miss | — |
| gym-front | Release | 45 | miss | — |
| gym-side | Ball lift | 39 | miss | — |
| blocked-a | Release | 29 | miss | — |
| blocked-b | Release | 13 | miss | — |
| bounce | Ball lift | absent | clear | — |
| bounce | Release | absent | clear | — |

## Tracking coverage

Counts measure availability only. A missing pose can also prevent a false positive.

| Clip | Frames | Selected pose | Shooting wrist | Ball track | Assisted markers |
| --- | ---: | ---: | ---: | ---: | --- |
| gym-front.mp4 | 80 | 70 | 58 | 43 | — |
| gym-side.mp4 | 109 | 53 | 53 | 96 | — |
| blocked-a.mp4 | 38 | 38 | 36 | 15 | — |
| blocked-b.mp4 | 49 | 44 | 43 | 37 | — |
| bounce.mp4 | 108 | 0 | 0 | 46 | — |

## Locations near release

Each symbol represents one labeled frame. + within tolerance, x outside, - missing.

| Clip | Ball | Shoulder |
| --- | --- | --- |
| gym-front | `++x-++-+` | `++++++++` |
| gym-side | `-xxxxxxx` | `+++++---` |

- Ball 5/16
- Shoulder 13/16
- False alarms 0/1
- Controls with pose 0/1
