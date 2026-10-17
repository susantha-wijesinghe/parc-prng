#!/usr/bin/env python3
# poisson_gate.py - Poisson tail test for an observed collision count
# Author: W.A. Susantha Wijesinghe
# Email: susantha@wyb.ac.lk
# Date: 15/10/2026
# SPDX-License-Identifier: MIT

"""Gate check: is an observed collision count statistically consistent
with the random-function expectation N(N-1)/2^65?

Usage: poisson_gate.py <observed_int> <n_blocks_int>

Computes the exact one-sided Poisson tail probability of a count at least
as extreme as the observed value (P(X<=observed) if observed is on the low
side of the mean, P(X>=observed) if on the high side), using lambda =
N(N-1)/2^65 exactly (no normal approximation -- lambda is small, ~8, where
a normal approximation would be poor anyway).

Exit code 0 ("OK", not significant) if that tail probability is >= 0.01;
exit code 1 ("BLOCK", significant) if < 0.01. Prints a one-line summary
either way.
"""
import sys
import math


def pmf(k, lam):
    return math.exp(-lam) * lam ** k / math.factorial(k)


def cdf_le(k, lam):
    return sum(pmf(i, lam) for i in range(0, k + 1))


def cdf_ge(k, lam):
    return 1.0 if k <= 0 else 1.0 - cdf_le(k - 1, lam)


def main():
    if len(sys.argv) != 3:
        print("Usage: poisson_gate.py <observed_int> <n_blocks_int>", file=sys.stderr)
        sys.exit(2)
    observed = int(sys.argv[1])
    n = int(sys.argv[2])
    lam = n * (n - 1) / (2.0 ** 65)

    if observed <= lam:
        p = cdf_le(observed, lam)
        direction = "low"
    else:
        p = cdf_ge(observed, lam)
        direction = "high"

    verdict = "BLOCK" if p < 0.01 else "OK"
    print(f"observed={observed} expected={lam:.6f} direction={direction} "
          f"p_tail={p:.6f} verdict={verdict}")
    sys.exit(1 if verdict == "BLOCK" else 0)


if __name__ == "__main__":
    main()
