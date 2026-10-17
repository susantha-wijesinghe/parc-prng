// nist_stream_gen.c - raw keystream generator for NIST STS and PractRand
// Author: W.A. Susantha Wijesinghe
// Email: susantha@wyb.ac.lk
// Date: 15/10/2026
// SPDX-License-Identifier: MIT
//
// Generates PARC, PRINCE-CTR, or PRINCE-OFB keystream and writes it as raw
// big-endian bytes, either to a file (NIST STS Binary input mode) or to
// stdout for direct piping into PractRand's RNG_test (stdin64).
//
// PRINCE-CTR: O_i = Enc(K, C_i), C_i = C0 + i  (counter + core)
// PRINCE-OFB: O_i = Enc(K, O_{i-1}), O_0 = F0   (register + core)
// PARC:       per parc_generator.c
//
// Usage: nist_stream_gen <parc|ctr|ofb> <k0_hex> <k1_hex> <c0_hex> <f0_hex> <num_blocks> <output_file>
//   (c0 is the counter seed, used by parc and ctr; f0 is the feedback/IV
//   seed, used by parc and ofb. Both are always required for a uniform
//   command line even though each mode only uses one of them.)
//
//   <output_file> may be "-" for stdout (for piping into RNG_test).
//   <num_blocks> <= 0 means "unbounded": generate indefinitely until the
//   downstream reader closes the pipe (SIGPIPE/EPIPE stops us), which is
//   the normal way to feed PractRand -- it decides how much to consume
//   via -tlmax, not us.
//
// Example (PractRand): ./nist_stream_gen parc <k0> <k1> <c0> <f0> 0 - | RNG_test stdin64 -tlmax 1G

#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "prince.h"
#include "parc_generator.h"

static int write_block_be(FILE *f, uint64_t block) {
    uint8_t buf[8];
    for (int i = 0; i < 8; i++) {
        buf[i] = (uint8_t)(block >> (56 - 8 * i));
    }
    return fwrite(buf, 1, 8, f) == 8 ? 0 : -1;
}

int main(int argc, char **argv) {
    if (argc != 8) {
        fprintf(stderr, "Usage: %s <parc|ctr|ofb> <k0_hex> <k1_hex> <c0_hex> <f0_hex> <num_blocks> <output_file|->\n", argv[0]);
        return 2;
    }

    const char *mode = argv[1];
    uint64_t k0 = strtoull(argv[2], NULL, 16);
    uint64_t k1 = strtoull(argv[3], NULL, 16);
    uint64_t c0 = strtoull(argv[4], NULL, 16);
    uint64_t f0 = strtoull(argv[5], NULL, 16);
    long long num_blocks = strtoll(argv[6], NULL, 10);
    int unbounded = (num_blocks <= 0);
    const char *out_path = argv[7];

    FILE *out;
    if (strcmp(out_path, "-") == 0) {
        out = stdout;
    } else {
        out = fopen(out_path, "wb");
        if (!out) {
            fprintf(stderr, "Could not open output file: %s\n", out_path);
            return 1;
        }
    }
    setvbuf(out, NULL, _IOFBF, 1 << 20); // 1 MB buffer, matters at multi-GB scale

    prince_key_t K = { k0, k1 };
    long long i;
    int werr = 0;

    if (strcmp(mode, "parc") == 0) {
        parc_state_t gen;
        parc_init(&gen, k0, k1, c0, f0);
        for (i = 0; unbounded || i < num_blocks; i++) {
            if (write_block_be(out, parc_next_block(&gen)) != 0) { werr = 1; break; }
        }
    } else if (strcmp(mode, "ctr") == 0) {
        uint64_t counter = c0;
        for (i = 0; unbounded || i < num_blocks; i++) {
            if (write_block_be(out, prince_encrypt(counter, K)) != 0) { werr = 1; break; }
            counter++;
        }
    } else if (strcmp(mode, "ofb") == 0) {
        uint64_t reg = f0;
        for (i = 0; unbounded || i < num_blocks; i++) {
            reg = prince_encrypt(reg, K);
            if (write_block_be(out, reg) != 0) { werr = 1; break; }
        }
    } else {
        fprintf(stderr, "Unknown mode: %s (expected parc, ctr, or ofb)\n", mode);
        if (out != stdout) fclose(out);
        return 2;
    }

    if (out != stdout) fclose(out);
    // A write failure while unbounded (downstream closed the pipe, e.g.
    // RNG_test finished reading -tlmax bytes) is the expected, successful
    // termination condition, not an error.
    return (werr && !unbounded) ? 1 : 0;
}
