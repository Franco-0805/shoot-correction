# ARC 0.7 · Video evaluation

8 clips · 494 frames with Core ML · ±2 frames at 30 fps

Misses stay in the timing denominator. Errors use detections only. Positive bias means late.
Wrist review shortcuts never count as detections. Unlabeled events are excluded.

| Group | Event | Detected | Within tolerance | MAE (ms) | Bias (ms) | False positives |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Three-pointer | Ball lift | 0/3 | 0/3 | — | — | — |
| Three-pointer | Takeoff | 0/2 | 0/2 | — | — | — |
| Three-pointer | Release | 0/3 | 0/3 | — | — | — |
| Three-pointer | Landing | 0/2 | 0/2 | — | — | — |
| Free throw | Ball lift | 0/1 | 0/1 | — | — | — |
| Free throw | Takeoff | — | — | — | — | 0/2 |
| Free throw | Release | 1/2 | 1/2 | 0.0 | 0.0 | — |
| Free throw | Landing | — | — | — | — | 0/2 |
| Free throw | Jump apex | — | — | — | — | 0/2 |
| Mid-range | Ball lift | 0/1 | 0/1 | — | — | — |
| Mid-range | Takeoff | 0/1 | 0/1 | — | — | — |
| Mid-range | Release | 0/1 | 0/1 | — | — | — |
| Mid-range | Landing | 0/1 | 0/1 | — | — | — |
| No shot | Ball lift | — | — | — | — | 0/2 |
| No shot | Release | — | — | — | — | 0/2 |

## Individual clips

| Clip | Event | Label frame | Result | Error (ms) |
| --- | --- | ---: | --- | ---: |
| three-a | Ball lift | 22 | miss | — |
| three-a | Takeoff | 34 | miss | — |
| three-a | Release | 39 | miss | — |
| three-a | Landing | 46 | miss | — |
| three-b | Ball lift | 24 | miss | — |
| three-b | Release | 35 | miss | — |
| three-c | Ball lift | 26 | miss | — |
| three-c | Takeoff | 44 | miss | — |
| three-c | Release | 44 | miss | — |
| three-c | Landing | 49 | miss | — |
| free-a | Ball lift | 35 | miss | — |
| free-a | Release | 54 | miss | — |
| free-a | Takeoff | absent | clear | — |
| free-a | Jump apex | absent | clear | — |
| free-a | Landing | absent | clear | — |
| free-b | Release | 14 | within | +0.0 |
| free-b | Takeoff | absent | clear | — |
| free-b | Jump apex | absent | clear | — |
| free-b | Landing | absent | clear | — |
| mid-a | Ball lift | 34 | miss | — |
| mid-a | Takeoff | 45 | miss | — |
| mid-a | Release | 51 | miss | — |
| mid-a | Landing | 54 | miss | — |
| dribble | Ball lift | absent | clear | — |
| dribble | Release | absent | clear | — |
| pass-only | Ball lift | absent | clear | — |
| pass-only | Release | absent | clear | — |
