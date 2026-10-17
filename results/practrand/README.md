# PractRand

PractRand 0.96 results for 3 modes (`parc`, `ctr`, `ofb`) × 2 keys (`key0`, `key1`), 32 GB per stream, with folded/low-bit-emphasis tests (`-tf 1`). No run produced a FAIL-tier result.

## Layout

```
results/practrand/
  <mode>/key<N>/practrand_report.log   full RNG_test output, followed by the `time` output
```

## Keys and seeds (64-bit hex)

`key0` and `key1` are the first two rows of the key table in `results/nist/README.md`.

| key | k0 | k1 | C0 | F-1 |
|---|---|---|---|---|
| key0 | `bcd7fb5e6967d9e8` | `77fb2c0a9f29f78f` | `583e4eeaaac45350` | `becccfc892529f2f` |
| key1 | `0063bb62d4ca91d7` | `59973a93bdfec7ce` | `bd414344bf0cdf4a` | `49b0761aa1aa2a9b` |

## How the files were produced

```
cd c && gcc -O2 -o nist_stream_gen prince.c parc_generator.c nist_stream_gen.c
time ./nist_stream_gen <parc|ctr|ofb> <k0> <k1> <C0> <F-1> 0 - | RNG_test stdin64 -tlmax 32G -tf 1
```

A block count of 0 makes `nist_stream_gen` write until `RNG_test` closes the pipe. The wall-clock times of the `parc` runs (about 21 h, against about 7 h for `ctr` and `ofb`) include periods when the host was asleep.

No paths or host names appear in these logs, so nothing was replaced.
