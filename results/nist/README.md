# NIST SP 800-22, ten-key campaign

Result files for the ten-key NIST SP 800-22 campaign: 3 modes (`parc`, `ctr`, `ofb`) × 10 keys × 100 sequences × 1 Mbit, all 15 tests, run with NIST STS 2.1.2 (`assess`) at its default parameters (block frequency M=128, non-overlapping/overlapping template m=9, approximate entropy m=10, serial m=16, linear complexity M=500).

## Layout

```
results/nist/
  <mode>/key<N>/finalAnalysisReport.txt   assess summary report
  <mode>/key<N>/assess_console.log        console transcript of the assess run
  aggregate_nist.py                       parses all 30 reports
  nist_aggregate.json                     output of aggregate_nist.py (passed/total per test per mode)
  run_assess.exp, run_nist_campaign.sh    driver (recreated for v1.1, see below)
  rerun_v1.1_parc_key0.txt                re-run of PARC key0 with that driver (byte-identical)
```

`<mode>` is `parc`, `ctr` or `ofb`; `key<N>` is `key0` to `key9`, matching the key table below.

## Keys and seeds (64-bit hex)

Generated with Python's `random.seed(20260914)`, drawing four 64-bit values per row in the order k0, k1, C0, F-1:

```python
import random
random.seed(20260914)
for i in range(10):
    k0, k1, c0, f0 = (random.getrandbits(64) for _ in range(4))
    print(f"key{i} {k0:016x} {k1:016x} {c0:016x} {f0:016x}")
```
 The same ten rows are used for all three modes: `parc` uses `C0` and `F-1`, `ctr` uses `C0`, and `ofb` uses `F-1` as its register seed.

| key | k0 | k1 | C0 | F-1 |
|---|---|---|---|---|
| key0 | `bcd7fb5e6967d9e8` | `77fb2c0a9f29f78f` | `583e4eeaaac45350` | `becccfc892529f2f` |
| key1 | `0063bb62d4ca91d7` | `59973a93bdfec7ce` | `bd414344bf0cdf4a` | `49b0761aa1aa2a9b` |
| key2 | `d9cf9029d17dfb4c` | `aecf293c87c571ec` | `8b9f45a630e909c7` | `48e0171fa6de3477` |
| key3 | `5d4dece30fbbe809` | `c8e083e6b8d71a75` | `56d3ae9629bac30f` | `1b09a7dc39e35af8` |
| key4 | `c50c6445c946aff6` | `806625391869c2e2` | `da7bfc6d58c668e5` | `42e7bf9cd7707025` |
| key5 | `e413849678f15ba4` | `097d925671e0bf7d` | `de9e1df276a3eb29` | `b9c58a3fc8aa6956` |
| key6 | `339e239f170a9bb4` | `e0aeb37581d27b8e` | `3e4b315b52c8c893` | `6629108a8b9d65af` |
| key7 | `2fa74abce7cf72bb` | `ef0cc43adfba2d34` | `200d5a339c65bf07` | `0f56bd3d49f80960` |
| key8 | `fce05dbc60f931b4` | `ae2e9f10e0ec9480` | `7a9ddd80204697d3` | `77b91bb4bb121af5` |
| key9 | `cdae568cde7bd671` | `19cf09e58b538b6f` | `7c254a411930c2ef` | `e9a526a0568e84ac` |

## How the files were produced

```
cd c && gcc -O2 -o nist_stream_gen prince.c parc_generator.c nist_stream_gen.c
./nist_stream_gen <parc|ctr|ofb> <k0> <k1> <C0> <F-1> 1562500 stream.bin
```

1,562,500 blocks = 100 sequences × 1,000,000 bits / 64 bits per block. Each `stream.bin` was then given to `assess 1000000` with these answers to its prompts: generator 0 (input file), the stream file, 1 (apply all 15 tests), 0 (keep the default parameters listed above), 100 bitstreams, input mode 1 (binary). The significance level is the STS default, α = 0.01 (`ALPHA` in STS's `include/defs.h`). The prompt sequence is visible in every `assess_console.log`.

The 30 combinations were run one after another, from 2026-09-14 13:26 to 17:26 local time, about 4.0 h (Table 2 of the paper). These times are transcribed from the lab log of 2026-09-14; raw output not retained.

### Driver (recreated for v1.1)

The original driver was not kept. `run_assess.exp` (an `expect` script) and `run_nist_campaign.sh` recreate it from the recorded prompt sequence:

```
sh results/nist/run_nist_campaign.sh <sts_dir> <stream_dir> <out_dir>            # all 30 combinations
sh results/nist/run_nist_campaign.sh <sts_dir> <stream_dir> <out_dir> parc:0     # one combination
```

`<sts_dir>` is an STS 2.1.2 build directory. The driver writes `<out_dir>/<mode>/key<N>/finalAnalysisReport.txt` and `assess_console.log`, with the stream directory replaced by `<stream_dir>`. `rerun_v1.1_parc_key0.txt` records a re-run of PARC key0 with this driver. Both its report and its console log are byte-identical to the deposited files. That run took 8 min 13 s, which gives about 4.1 h for all 30.

## Rows flagged by STS

STS marks a proportion with `*` when the pass count falls outside (1−α) ± 3·sqrt(α(1−α)/n), times n and truncated to an integer, where n is the number of sequences for that row. For n = 100 this flags 95/100 or less. For the random excursion tests, n is the number of qualifying sequences (53 to 72 here). The 30 reports contain 20 flagged rows:

- NonOverlappingTemplate: 14 (PARC 1, CTR 5, OFB 8; thirteen at 95/100, one at 94/100);
- PARC key8, RandomExcursionsVariant, x = +6, +7, +8: 53/57 each (threshold 54);
- CTR key1, Rank: 95/100 (threshold 96);
- CTR key4, RandomExcursions, x = +1: 52/56; RandomExcursionsVariant, x = +1: 52/56 (threshold 53).

Computed row by row from each row's n with a pass probability of 0.99, an ideal generator gives 18.5 flagged rows in expectation over the 5640 rows. A count of 20 or more has probability 0.39. No uniformity P-value is below 0.0001, so no row carries the uniformity flag.

To recompute the aggregate:

```
python3 results/nist/aggregate_nist.py
```

The script reads the 30 reports next to it and rewrites `nist_aggregate.json`.

In the report and console files, the local directory that held the input streams has been replaced with the placeholder `<stream_dir>`.
