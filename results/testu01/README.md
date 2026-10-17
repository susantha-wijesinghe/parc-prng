# TestU01

TestU01 1.2.3 results for 3 modes (`parc`, `ctr`, `ofb`) × 2 keys (`key0`, `key1`). Each run is a targeted subset of 22 of the 96 Crush sub-tests, run with `bbattery_RepeatCrush`; these are the families most sensitive to linear or algebraic structure in counter-based constructions. The full Crush and BigCrush batteries were not run.

| Family | Crush indices | Variants |
|---|---|---|
| CollisionOver | 3–10 | t = 2, 4, 8, 20 (two bit offsets each) |
| BirthdaySpacings | 11–17 | t = 2, 3, 4, 7, 8 |
| ClosePairs / ClosePairsBitMatch | 18–22 | t = 2, 3, 7 / t = 2, 4 |
| LinearComp | 71–72 | r = 0, r = 29 |

Each run reports 38 statistics (228 in total). All are inside TestU01's [0.001, 0.999] window except one in `parc_key1`: `CollisionOver`, t = 4, r = 0, p = 2.6e-4.

## Layout

```
results/testu01/
  <mode>_key<N>.log   full TestU01 output, followed by the `time` output
```

## Keys and seeds

`key0` and `key1` are the first two rows of the key table in `results/nist/README.md`.

## How the files were produced

The harness `c/testu01_harness.c` links the C reference implementation into TestU01 through `unif01_CreateExternGenBits`, so no intermediate stream files are used. With TestU01 installed under `<prefix>`:

```
cd c
gcc -O2 -Wall -I. -I<prefix>/include -o testu01_harness testu01_harness.c \
    prince.c parc_generator.c -L<prefix>/lib -ltestu01 -lprobdist -lmylib -lm \
    -Wl,-rpath,<prefix>/lib
time ./testu01_harness <parc|ctr|ofb> <k0> <k1> <C0> <F-1> targetedcrush
```

In these logs the host name printed by TestU01 has been replaced with the placeholder `<host>`.
