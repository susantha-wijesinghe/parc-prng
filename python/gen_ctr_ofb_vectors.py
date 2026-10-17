#!/usr/bin/env python3
# gen_ctr_ofb_vectors.py - PRINCE-CTR/OFB cross-check fixture generator
# Author: W.A. Susantha Wijesinghe
# Email: susantha@wyb.ac.lk
# Date: 15/10/2026
# SPDX-License-Identifier: MIT

"""Generate RTL cross-check fixtures for the PRINCE-CTR / PRINCE-OFB
wrappers (HDL/prince_ctr.v, HDL/prince_ofb.v).

Uses the same key/seed as fixtures/cross_check_case_a.txt (the PARC
cross-check fixture) for consistency across all four designs. Formulas
match c/nist_stream_gen.c's ctr/ofb modes exactly:

    CTR: O_i = Enc(K, C_i), C_i = C0 + i
    OFB: O_i = Enc(K, O_{i-1}), O_0 = F0

Output format (one file per mode): first line "k0 k1 seed", then one line
per block: "<index> <O_i>", all hex, matching the style of
gen_cross_check_vectors.py / cross_check_case_a.txt.
"""

from prince import prince_encrypt

K0 = 0x0123456789ABCDEF
K1 = 0xFEDCBA9876543210
COUNTER_INIT = 5
FEEDBACK_INIT = 0xDEADBEEF
N = 1000

KEY = (K0 << 64) | K1


def gen_ctr():
    with open("../fixtures/cross_check_ctr.txt", "w") as f:
        f.write(f"{K0:016x} {K1:016x} {COUNTER_INIT:016x}\n")
        c = COUNTER_INIT
        for i in range(N):
            o = prince_encrypt(c, KEY)
            f.write(f"{i} {o:016x}\n")
            c = (c + 1) & 0xFFFFFFFFFFFFFFFF


def gen_ofb():
    with open("../fixtures/cross_check_ofb.txt", "w") as f:
        f.write(f"{K0:016x} {K1:016x} {FEEDBACK_INIT:016x}\n")
        reg = FEEDBACK_INIT
        for i in range(N):
            reg = prince_encrypt(reg, KEY)
            f.write(f"{i} {reg:016x}\n")


if __name__ == "__main__":
    gen_ctr()
    gen_ofb()
    print(f"Wrote {N}-block CTR and OFB fixtures "
          f"(k0={K0:016x} k1={K1:016x} c0={COUNTER_INIT:016x} f0={FEEDBACK_INIT:016x})")
