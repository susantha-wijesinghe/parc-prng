# 64-bit output-collision test

PRINCE-CTR and PRINCE-OFB output a keyed permutation of the counter (CTR) or iterate a permutation from the seed (OFB), so neither can repeat a 64-bit output block within a run of this length. A PARC output block combines two PRINCE evaluations through XOR feedback and is not a permutation of the counter. It is therefore expected to repeat at the rate of a random function.

For each run, N = 2^34 consecutive 64-bit output blocks were generated and every pair of positions i ≠ j with identical output was counted. Under a random function the expected count is N(N−1)/2^65 ≈ 8.0. The keys and seeds are rows `key0` and `key1` of the table in `results/nist/README.md`. Three runs were made: `parc_key0`, `ctr_key0` and `parc_key1`. `parc_key1` ran in index-tracking mode, which records the positions of every colliding pair as well as the count.

| Run | Observed | Expected |
|---|---|---|
| parc_key0 | 6 | 8.0 |
| ctr_key0 | 0 | 8.0 |
| parc_key1 | 4 | 8.0 |
| positive control (48-bit, N = 2^30) | 2045 | 2048.0 |

The positive control is described in `positive_control.md`.

## Layout

```
results/collision/
  results.csv                 one row per run: label, mode, N, values counted, observed and expected collisions, finish time (Unix)
  parc_key1_pairs.csv         the four colliding pairs of parc_key1: index_i, index_j, counter_i, counter_j, distance, value
  progress.csv                milestone records (about every 8 segments) for the three runs and for short validation runs
                              (crash/resume tests, a positive control at a 48-bit codomain, index-mode tests)
  logs/<label>_run.log        generator output, one line per 2^25-block segment
  logs/<label>_supervisor.log run supervisor log (scripts/collision_run.sh)
  logs/collision_campaign.log campaign orchestrator log (scripts/collision_campaign.sh)
  logs/collision_campaign_stdout.log  finalize output (counts and pair-file path)
  logs/collision_gate_result.txt Poisson check on parc_key0 before parc_key1 was started (scripts/poisson_gate.py)
  checkpoints/<label>/checkpoint.bin              final generator checkpoint of each run
  checkpoints/parc_key1/segment_checkpoints.csv   (blocks_done, feedback state) after every segment of parc_key1
  positive_control.md         the 48-bit positive control at N = 2^30 (construction, count, expectation, timing)
  logs/confirm_pairs_parc_key1.log      serial-model re-computation of the 8 indices of parc_key1_pairs.csv
  logs/verify_parallel_vs_serial.txt    2^24-block byte-for-byte check of the parallel generator against the serial model
```

Only `parc_key1` kept a per-segment checkpoint history. For `parc_key0` and `ctr_key0` only the final `checkpoint.bin` exists, because the harness overwrites that file in place after each segment.

`parc_key1` reports its result in `parc_key1_pairs.csv`, not in `results.csv`. Its `results.csv` row was therefore added afterwards from that file (four pairs). The row's timestamp is the time its supervisor log records for finalization.

The raw generator output (bucket files of about 128 GiB per run, and about 256 GiB for the index-tracking run) is not included.

## Statistical gate before parc_key1

`scripts/collision_campaign.sh` ran the three runs in the order parc_key0, ctr_key0, parc_key1. After parc_key0 was finalized, it called `scripts/poisson_gate.py` on the observed count. The gate computes the exact one-sided Poisson tail of the observed count under lambda = N(N-1)/2^65: P(X <= observed) when the count is below lambda, P(X >= observed) when above. If that tail probability is below 0.01, the verdict is BLOCK. ctr_key0 still runs and is recorded, but parc_key1 is not started. At N = 2^34 the gate blocks for an observed count of 0 or 1, or for 16 or more. For parc_key0 the result was `observed=6 expected=8.000000 direction=low p_tail=0.313374 verdict=OK` (`logs/collision_gate_result.txt`, `logs/collision_campaign.log` at 2026-10-04T01:28:09Z), so parc_key1 was started.

The gate was added while parc_key0 was already running and before it finished. parc_key0 started at 2026-10-03T08:33:47Z and finalized at 2026-10-04T01:27:52Z (`logs/parc_key0_supervisor.log`). The gate was committed at 2026-10-03T09:21:26Z in the development repository, about 48 min after parc_key0 started and about 16 h before it finished. The orchestrator was restarted 34 s earlier, at 09:20:52Z (`logs/collision_campaign.log`). The lab log of 2026-10-03 states that this restart loaded the gate and that the running parc_key0 process was not touched; raw output not retained.

## Crash/resume test

Before the production runs, the checkpointing was tested with PARC, key0, N = 3 x 2^25 = 100,663,296 blocks and 6 threads (rows `crashtest_full`, `crashtest_resume`, `crashtest_resume2` of `progress.csv`):

1. uninterrupted;
2. killed (`kill -9`) before the first segment checkpoint, then resumed from block 0;
3. killed in the middle of segment 2, after the segment-1 checkpoint (33,554,432 blocks), then resumed with the partial segment-2 bucket data truncated.

All three finalized with `values_counted=100663296, observed_collisions=0` (expected 0.000275). These counts are transcribed from the lab log of 2026-10-03; raw output not retained. `progress.csv` holds only the block counts and elapsed times of the three runs.

## How the files were produced

```
gcc -O2 -pthread -o scripts/collision_gen scripts/collision_gen.c c/prince.c
gcc -O2 -o scripts/confirm_pairs scripts/confirm_pairs.c c/prince.c c/parc_generator.c
scripts/collision_campaign.sh
```

`collision_campaign.sh` runs `parc_key0`, `ctr_key0` and `parc_key1` one at a time through `collision_run.sh`, with 6 threads. The generator bucket-sorts outputs by their top 7 bits as it goes and writes a crash-safe checkpoint after every 2^25-block segment. Re-running the same command resumes from the last checkpoint. `collision_gen finalize` (or `finalizeidx`) then sorts each bucket and counts equal values.

PARC runs in parallel because both PRINCE evaluations of a block depend only on the counter. The XOR feedback is resolved per segment by a prefix-XOR over thread chunks. `collision_gen verify` writes the same stream in order, so it can be compared byte for byte with `c/nist_stream_gen`.

To re-verify the four pairs with the serial reference model, starting each walk from the nearest segment checkpoint:

```
scripts/confirm_pairs 0063bb62d4ca91d7 59973a93bdfec7ce bd414344bf0cdf4a 49b0761aa1aa2a9b \
    results/collision/checkpoints/parc_key1/segment_checkpoints.csv \
    results/collision/parc_key1_pairs.csv
```

In the log files, each run directory has been replaced with the placeholder `<run_dir>` and the repository location with `<repo>`. Script and folder names inside the logs were updated to the names used in this repository.
