# gen_cross_check_vectors.py - PARC cross-check fixture generator
# Author: W.A. Susantha Wijesinghe
# Email: susantha@wyb.ac.lk
# Date: 15/10/2026
# SPDX-License-Identifier: MIT

# Writes per-block (f_i, r_i, O_i) values for 1000 PARC blocks to
# fixtures/cross_check_case_a.txt. Used by c/test_cross_check.c and
# HDL/tb_cross_check_fixture.v.
#
# Regenerate with: cd python && python3 gen_cross_check_vectors.py

from prince import prince_encrypt, prince_reflect_encrypt
from parc_generator import PARCGenerator

K0 = 0x0123456789ABCDEF
K1 = 0xFEDCBA9876543210
COUNTER_INIT = 5
FEEDBACK_INIT = 0x00000000DEADBEEF
N_BLOCKS = 1000

OUT_PATH = "../fixtures/cross_check_case_a.txt"


def main():
    K = (K0 << 64) | K1
    gen = PARCGenerator(K, counter_init=COUNTER_INIT, feedback_init=FEEDBACK_INIT)

    with open(OUT_PATH, "w") as fh:
        fh.write(f"{K0:016x} {K1:016x} {COUNTER_INIT:016x} {FEEDBACK_INIT:016x}\n")
        for i in range(N_BLOCKS):
            counter = gen.counter
            f_i = prince_encrypt(counter, K)
            r_i = prince_reflect_encrypt(counter, K0, K1)
            o_i = gen.next_block()
            fh.write(f"{i} {f_i:016x} {r_i:016x} {o_i:016x}\n")

    print(f"Wrote {N_BLOCKS} cross-check vectors to {OUT_PATH}")
    print(f"k0={K0:016x} k1={K1:016x} counter_init={COUNTER_INIT:016x} "
          f"feedback_init={FEEDBACK_INIT:016x}")


if __name__ == "__main__":
    main()
