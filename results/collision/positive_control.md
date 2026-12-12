# Positive control: 48-bit codomain, N = 2^30

The positive control checks that the harness finds repeats at the rate expected of random data. It uses a source that, unlike PRINCE-CTR, is not a permutation of the counter. Construction (`scripts/collision_gen.c`, `posctrl_worker`), with K = (k0, k1), K' = (~k0, k1) and C_i = C0 + i:

    v_i = ( (E_K(C_i) & 0xFFFFFFFF00000000) | (E_K'(C_i) & 0x00000000FFFFFFFF) ) & 0x0000FFFFFFFFFFFF

The mask is set by `POSCTRL_MASK_BITS=48`. v_i is bits 47-32 of E_K(C_i) (16 bits) followed by bits 31-0 of E_K'(C_i) (32 bits), a 48-bit value. Key: key0 of `results/nist/README.md` (k0 = bcd7fb5e6967d9e8, k1 = 77fb2c0a9f29f78f, C0 = 583e4eeaaac45350).

## Result

| Quantity | Value |
|---|---|
| N | 2^30 = 1,073,741,824 |
| values_counted | 1,073,741,824 |
| Observed colliding pairs | **2045** |
| Expected, N(N-1)/2^49 | 2047.999998 |
| sigma = sqrt(expected) | 45.255 |
| z = (2045 - 2048)/45.255 | -0.066 |

`collision_gen finalize` prints `expected=0.031250`, which is N(N-1)/2^65 for a 64-bit codomain. finalize does not know about the 48-bit mask, so the correct expectation, 2048.0, is computed separately as above.

## Runs

- **Original run (2026-10-03):** 2045 colliding pairs, generation 2791.2 s, 6 threads. The count and the generation time are transcribed from the lab log of 2026-10-03; raw output not retained. The progress milestones of that run are the `posctrl_2e30_48bit` rows of `progress.csv` (last row: 1,073,741,824 blocks at 2791.1 s).
- **Re-run for v1.1 (2026-12-12):** same code (tag v1.0), same key, on the same computer (Intel Core i5-8500, 6 threads). It reproduced the count exactly: **2045**. Generation 2062.3 s (wall-clock 2062.39 s), finalize 209.21 s, from 02:11:55Z to 02:49:47Z.

Commands (repository root):

    gcc -O2 -Wall -pthread -o scripts/collision_gen scripts/collision_gen.c c/prince.c
    POSCTRL_MASK_BITS=48 ./scripts/collision_gen run posctrl bcd7fb5e6967d9e8 77fb2c0a9f29f78f 583e4eeaaac45350 becccfc892529f2f 1073741824 <run_dir> 6
    POSCTRL_MASK_BITS=48 ./scripts/collision_gen finalize <run_dir> <csv> posctrl_2e30_48bit

The fifth argument (F-1) is ignored in posctrl mode. The run needs about 8 GiB of disk (2^30 eight-byte records).

Console output of the re-run (segment lines omitted; there are 32 of them; run directory replaced by `<run_dir>`):

```
start 2026-12-12T02:11:55Z
POSCTRL_MASK_BITS=48 -> mask=0000ffffffffffff
Starting fresh run <run_dir>: mode=posctrl n=1073741824 threads=6
[<run_dir>] generation complete: 1073741824 blocks, 2062.3s total
real 2062.39
user 10353.13
sys 38.94
run exit=0 at 2026-12-12T02:46:17Z
POSCTRL_MASK_BITS=48 -> mask=0000ffffffffffff
FINALIZE posctrl_2e30_48bit: n=1073741824 values_counted=1073741824 observed_collisions=2045 expected=0.031250
real 209.21
user 187.08
sys 11.96
finalize exit=0 at 2026-12-12T02:49:47Z
posctrl_2e30_48bit,posctrl,1073741824,1073741824,2045,0.031250,1797043787
```

The last line is the CSV row written by finalize: label, mode, n_total, values_counted, observed_collisions, 64-bit expectation, Unix time.
