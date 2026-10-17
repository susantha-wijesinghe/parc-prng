# 64-bit output-collision test

PRINCE-CTR and PRINCE-OFB output a keyed permutation of the counter (CTR) or iterate a permutation from the seed (OFB), so neither can repeat a 64-bit output block within a run of this length. A PARC output block combines two PRINCE evaluations through XOR feedback and is not a permutation of the counter. It is therefore expected to repeat at the rate of a random function.

For each run, N = 2^34 consecutive 64-bit output blocks were generated and every pair of positions i ≠ j with identical output was counted. Under a random function the expected count is N(N−1)/2^65 ≈ 8.0. The keys and seeds are rows `key0` and `key1` of the table in `results/nist/README.md`. Three runs were made: `parc_key0`, `ctr_key0` and `parc_key1`. `parc_key1` ran in index-tracking mode, which records the positions of every colliding pair as well as the count.

| Run | Observed | Expected |
|---|---|---|
| parc_key0 | 6 | 8.0 |
| ctr_key0 | 0 | 8.0 |
| parc_key1 | 4 | 8.0 |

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
```

`parc_key1` reports its result in `parc_key1_pairs.csv`, not in `results.csv`. Its `results.csv` row was therefore added afterwards from that file (four pairs). The row's timestamp is the time its supervisor log records for finalization.

The raw generator output (bucket files of about 128 GiB per run, and about 256 GiB for the index-tracking run) is not included.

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
