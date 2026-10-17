# PARC: Cipher-Aware Reflective Pseudo-Random Number Generation on FPGA

This repository contains the reference implementations, RTL sources, scripts, and result files for the paper:

> W.A. Susantha Wijesinghe, "PARC: A Cipher-Aware Reflective Architecture for Lightweight Pseudo-Random Number Generation on FPGA," manuscript submitted to the *Journal of Cryptographic Engineering*.

## Overview

PARC is a pseudo-random number generation mode built on the PRINCE block cipher. For each 64-bit counter value, it computes the PRINCE encryption and, through the alpha-reflection property of PRINCE, the decryption under the same key. The two results are combined through XOR feedback:

```
f_i = E_K(C_i),   r_i = D_K(C_i)
O_i = f_i XOR F_{i-1}
F_i = r_i XOR O_i,   C_{i+1} = C_i + 1 mod 2^64
```

Both branches use the same master key `K = k0 || k1`. The reflected branch is computed by the same PRINCE round function with the whitening keys swapped and `k1 XOR alpha` as the core key, where `alpha = 0xC0AC29B7C97C50DD`.

The repository provides:

- Python and C reference models of PRINCE and PARC, with CTR and OFB stream generation.
- Verilog-2005 RTL for single-core and dual-core PARC and for the CTR and OFB baselines, with testbenches.
- The Vivado constraints and the power-analysis flow.
- The result files behind the tables of the paper.

## Repository layout

| Folder | Contents |
|---|---|
| `python/` | Python reference models and vector generators |
| `c/` | C reference models, stream generator for the test batteries, TestU01 harness, and self-tests |
| `HDL/` | RTL sources and testbenches |
| `vivado/` | Constraints and Vivado flow scripts |
| `kat/` | Known-answer test vectors (Table 1 of the paper) |
| `fixtures/` | 1000-block cross-check fixtures shared by the Python, C, and RTL models |
| `scripts/` | Collision-test generator, pair-confirmation tool, and analysis scripts |
| `results/` | NIST SP 800-22, PractRand, TestU01, collision-test, and Vivado result files |

## Mapping to the paper

| Paper item | Files |
|---|---|
| Table 1, known-answer vectors | `kat/table1_kat.txt` |
| Table 2, evaluation campaigns | Logs in `results/` |
| Table 3, ten-key NIST SP 800-22 campaign | `results/nist/` |
| PractRand and TestU01 results (Section 4.1) | `results/practrand/`, `results/testu01/` |
| Table 4, collision counts | `results/collision/results.csv`, `results/collision/logs/` |
| Table 5, confirmed collision pairs of PARC key1 | `results/collision/parc_key1_pairs.csv` |
| Tables 6 and 7, FPGA results | `results/vivado/` |

## Building and testing

### Requirements

The build and test commands below were run with:

- C compiler: Apple clang 17.0.0, invoked as `gcc` (C99, POSIX threads for `scripts/collision_gen.c`)
- Python 3.14.2 (standard library only)
- Icarus Verilog 12.0

The deposited result files were produced with:

- NIST STS 2.1.2 (`assess`), for `results/nist/`
- PractRand 0.96 (`RNG_test`), for `results/practrand/`
- TestU01 1.2.3, for `results/testu01/` (needed only to build `c/testu01_harness.c`)
- Xilinx Vivado 2022.2 on Ubuntu 22.04, for `results/vivado/`

The commands for those tools are given in the README of each `results/` folder.

### Reference models and self-tests

Build the C code (from the repository root):

```
cd c
gcc -O2 -Wall -o test_prince prince.c test_prince.c
gcc -O2 -Wall -o test_cross_check prince.c parc_generator.c test_cross_check.c
gcc -O2 -Wall -o parc_test prince.c parc_generator.c parc_generator_main.c
gcc -O2 -Wall -o nist_stream_gen prince.c parc_generator.c nist_stream_gen.c
cd ..
gcc -O2 -Wall -pthread -o scripts/collision_gen scripts/collision_gen.c c/prince.c
gcc -O2 -Wall -o scripts/confirm_pairs scripts/confirm_pairs.c c/prince.c c/parc_generator.c
```

Run the C self-tests (from `c/`, so that the fixture path resolves):

```
cd c
./test_prince          # PRINCE encryption/decryption test vectors
./test_cross_check     # 1000/1000 blocks bit-exact against fixtures/cross_check_case_a.txt
./parc_test            # PRINCE vectors and PARC example output
```

Run the Python tests (from `python/`):

```
cd python
python3 test_reflection.py   # reflected branch equals PRINCE decryption (205 cases)
python3 prince.py            # PRINCE encryption/decryption test vectors
python3 parc_generator.py    # PARC example output and determinism check
```

`python3 gen_cross_check_vectors.py` and `python3 gen_ctr_ofb_vectors.py` regenerate the three files in `fixtures/`.

### RTL simulation

From `HDL/`, so that the `../fixtures/` paths resolve:

```
cd HDL
iverilog -g2005 -o tb_cc prince_enc.v parc_rng_single.v parc_rng_dual.v tb_cross_check_fixture.v && vvp -n tb_cc
iverilog -g2005 -o tb_co prince_enc.v prince_ctr.v prince_ofb.v tb_ctr_ofb_cross_check.v && vvp -n tb_co
```

The first command checks f_i, r_i and O_i of both PARC designs against the 1000-block fixture. The second checks the CTR and OFB baselines. Each prints `RESULT: PASS`. The self-checking unit testbenches run the same way:

```
iverilog -g2005 -o tb_pe prince_enc.v tb_prince_enc.v && vvp -n tb_pe
iverilog -g2005 -o tb_s prince_enc.v parc_rng_single.v tb_parc_rng_single.v && vvp -n tb_s
iverilog -g2005 -o tb_d prince_enc.v parc_rng_dual.v tb_parc_rng_dual.v && vvp -n tb_d
```

### FPGA implementation and power analysis

The results in `results/vivado/` were produced with Vivado 2022.2 for the Xilinx Artix-7 XC7A35T-1CPG236C, using out-of-context synthesis at a 100 MHz constraint and SAIF-based power analysis.

From `vivado/`, one call per design (`single`, `dual`, `ctr`, `ofb`), for example:

```
cd vivado
vivado -mode batch -source run_power_flow.tcl -tclargs single parc_rng_single \
    "prince_enc.v parc_rng_single.v" tb_power_single tb_power_single.v ../vivado_runs
```

The arguments for all four designs are listed in `results/vivado/README.md`.

## Notes on the data

- The collision test generates 2^34 blocks per run, which is 128 GiB of output. The raw output is not included. The repository contains the counts, the run logs, the checkpoint records, and the four collision pairs found for PARC key1, which can be re-verified with `scripts/confirm_pairs.c`.
- Local file paths and host names in the raw tool output have been replaced with neutral placeholders. Each folder in `results/` states the replacement used.

## License

This project is released under the MIT License. See `LICENSE`.

## Contact

W.A. Susantha Wijesinghe, Department of Electronics, Wayamba University of Sri Lanka
Email: susantha@wyb.ac.lk
