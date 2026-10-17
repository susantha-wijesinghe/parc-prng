# test_reflection.py - test that the PARC reflected branch equals PRINCE decryption
# Author: W.A. Susantha Wijesinghe
# Email: susantha@wyb.ac.lk
# Date: 15/10/2026
# SPDX-License-Identifier: MIT

# Verifies r_i = prince_reflect_encrypt(C_i, k0, k1) == prince_decrypt(C_i, K)
# for K = k0||k1, per the alpha-reflection relation (Borghoff et al.):
#     PRINCE^-1_{k0||k0'||k1}(P) = PRINCE_{k0'||k0||(k1 XOR alpha)}(P)

import random
import sys

from prince import prince_decrypt, prince_reflect_encrypt

MASK64 = 0xFFFFFFFFFFFFFFFF

EDGE_CASES = [
    (0x0000000000000000, 0x0000000000000000, 0x0000000000000000),
    (0xFFFFFFFFFFFFFFFF, 0x0000000000000000, 0x0000000000000000),
    (0x0000000000000000, 0xFFFFFFFFFFFFFFFF, 0x0000000000000000),
    (0xFFFFFFFFFFFFFFFF, 0xFFFFFFFFFFFFFFFF, 0xFFFFFFFFFFFFFFFF),
    (0x0123456789ABCDEF, 0xFEDCBA9876543210, 0x1111222233334444),
]


def check(k0, k1, C, label):
    K = (k0 << 64) | k1
    r_i = prince_reflect_encrypt(C, k0, k1)
    d = prince_decrypt(C, K)
    ok = r_i == d
    status = "PASS" if ok else "FAIL"
    print(f"{status} [{label}] k0={k0:016x} k1={k1:016x} C_i={C:016x} "
          f"r_i={r_i:016x} D_K(C_i)={d:016x}")
    return ok


def main():
    all_ok = True

    print("--- Edge-case (k0,k1,C_i) triples ---")
    for i, (k0, k1, C) in enumerate(EDGE_CASES):
        all_ok &= check(k0, k1, C, f"edge {i}")

    print("\n--- Random (k0,k1,C_i) triples ---")
    random.seed(1337)
    n = 200
    for i in range(n):
        k0 = random.getrandbits(64)
        k1 = random.getrandbits(64)
        C = random.getrandbits(64)
        all_ok &= check(k0, k1, C, f"random {i}")

    print("\n--- Summary ---")
    if all_ok:
        print(f"All {len(EDGE_CASES) + n} checks passed: "
              f"prince_reflect_encrypt(C_i, k0, k1) == prince_decrypt(C_i, K) "
              f"in every case.")
    else:
        print("FAILURES DETECTED.")
        sys.exit(1)


if __name__ == "__main__":
    main()
