# Campaign wall-clock times (Table 2 of the paper)

This file rebuilds Table 2 row by row. Each row gives the file in this
repository that records the time and the number read from it. All runs
were made on one desktop computer (Intel Core i5-8500, 6 cores, 24 GiB).
None of the figures below is CPU time.

| Campaign | Table 2 (h) | Source file | Recorded value | Seconds | Hours |
|---|---:|---|---|---:|---:|
| NIST SP 800-22, 10 keys × 3 modes (30 runs, one after another) | 4.0 | none (see note 1) | launched 2026-09-14 13:26, finished 17:26 (local time) | 14,400 | 4.00 |
| PractRand v0.96, 2 keys × 3 modes, in parallel (longest run) | 21.3 | `practrand/parc/key1/practrand_report.log` | `real 1275m0.251s` | 76,500.3 | 21.25 |
| TestU01 Crush subset, 2 keys × 3 modes, in parallel (longest run) | 4.8 | `testu01/parc_key1.log` | `real 289m39.819s` | 17,379.8 | 4.83 |
| Collision test, positive control (48-bit), generation only | 0.8 | `collision/progress.csv`, last `posctrl_2e30_48bit` row | `elapsed_sec 2791.1` | 2,791.1 | 0.78 |
| Collision test, PARC key0 | 16.9 | `collision/logs/parc_key0_supervisor.log` | `2026-10-03T08:33:47Z attempt 1` → `2026-10-04T01:27:52Z FINALIZED` | 60,845 | 16.90 |
| Collision test, PRINCE-CTR key0 | 4.8 | `collision/logs/ctr_key0_supervisor.log` | `2026-10-04T01:28:09Z attempt 1` → `2026-10-04T06:18:05Z FINALIZED` | 17,396 | 4.83 |
| Collision test, PARC key1 (index tracking) | 18.9 | `collision/logs/parc_key1_supervisor.log` | `2026-10-04T06:18:14Z attempt 1` → `2026-10-05T01:14:14Z FINALIZEIDX done` | 68,160 | 18.93 |
| **Total (elapsed)** | **71.5** | | | **257,472.2** | **71.52** |

**Note 1 (NIST).** The NIST time is transcribed from the lab log of
2026-09-14; the raw output (batch log) was not retained. The deposited
`assess_console.log` files carry no timestamps. As a cross-check, the v1.1
re-run of one combination (PARC key0, `nist/rerun_v1.1_parc_key0.txt`)
took 8 min 13 s on the same computer. 30 such runs take about 4.1 h.

**Note 2 (positive control).** The time counts generation only. The
finalize (sort and count) time of that run was not recorded. The
generator's own log reported 2791.2 s, which is transcribed from the lab
log of 2026-10-03; the raw output (run log) was not retained. This
repository holds the last progress milestone, 2791.1 s. Either value
gives 0.78 h.

## Derivation of the two totals

**Elapsed total (71.5 h).** Each parallel campaign is counted once, at
its longest run:

```
  14,400.0   NIST (note 1)
+ 76,500.3   PractRand, longest run
+ 17,379.8   TestU01, longest run
+  2,791.1   positive control, generation
+ 60,845.0   PARC key0
+ 17,396.0   CTR key0
+ 68,160.0   PARC key1
= 257,472.2 s = 71.52 h
```

**Summed process time (135.4 h, Table 2 footnote a).** Each of the six
PractRand and six TestU01 processes is counted separately, using the
`real` line at the end of each log:

| Run | PractRand `real` | TestU01 `real` |
|---|---|---|
| ctr key0 | 411m50.041s | 155m24.743s |
| ctr key1 | 411m46.797s | 156m53.499s |
| ofb key0 | 411m47.857s | 155m25.048s |
| ofb key1 | 411m50.041s | 155m23.123s |
| parc key0 | 1274m56.750s | 289m35.929s |
| parc key1 | 1275m0.251s | 289m39.819s |
| **Sum** | **251,831.7 s (69.95 h)** | **72,142.2 s (20.04 h)** |

```
  14,400.0 + 251,831.7 + 72,142.2 + 2,791.1 + 60,845.0 + 17,396.0 + 68,160.0
= 487,566.0 s = 135.44 h
```

(Using the generator's 2791.2 s for the positive control changes each
total by 0.1 s.)

**PractRand and sleep (Table 2 footnote a).** The two PARC PractRand runs
include periods when the host was asleep. Their `user` time (800m50.707s
and 800m53.747s) is well below their `real` time. For the CTR and OFB runs
`user` is close to `real` (about 395m against 411m).

**Collision runs.** For each collision run, the generation time alone is
given on the `generation complete` line of `collision/logs/<run>_run.log`:
PARC key0 57,561.3 s, CTR key0 14,431.7 s, PARC key1 57,573.2 s. The rest
of each Table 2 time is the finalize step (bucket sort and count).
