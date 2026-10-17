// testu01_harness.c - TestU01 harness for PARC, PRINCE-CTR and PRINCE-OFB
// Author: W.A. Susantha Wijesinghe
// Email: susantha@wyb.ac.lk
// Date: 15/10/2026
// SPDX-License-Identifier: MIT
//
// Runs TestU01 batteries against PARC/PRINCE-CTR/OFB using the same C
// reference implementation (prince.c/parc_generator.c) as nist_stream_gen.c.
//
// Links the generator directly via unif01_CreateExternGenBits (generate
// on demand, no intermediate files -- Crush/BigCrush can consume more
// data than would be practical to pre-generate to a file).
//
// Usage: testu01_harness <parc|ctr|ofb> <k0_hex> <k1_hex> <c0_hex> <f0_hex> <smallcrush|crush|bigcrush|targetedcrush>
//
// Requires a local TestU01 1.2.3 build (headers + libtestu01/libprobdist/
// libmylib) -- not vendored here. Build TestU01 from
// github.com/umontreal-simul/TestU01-2009 (autotools: ./configure --prefix=<dir>
// && make && make install), then:
//   gcc -O2 -Wall -I. -I<prefix>/include -o testu01_harness testu01_harness.c \
//       prince.c parc_generator.c -L<prefix>/lib -ltestu01 -lprobdist -lmylib -lm \
//       -Wl,-rpath,<prefix>/lib

#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "prince.h"
#include "parc_generator.h"
#include "unif01.h"
#include "bbattery.h"

static char g_mode[8];
static prince_key_t g_K;
static uint64_t g_k0, g_k1;
static parc_state_t g_parc_state;
static uint64_t g_ctr_counter;
static uint64_t g_ofb_reg;

static uint64_t g_buf;
static int g_have_low_word; // 1 if g_buf's low 32 bits are still unreturned

static uint64_t next_block(void) {
    if (strcmp(g_mode, "parc") == 0) {
        return parc_next_block(&g_parc_state);
    } else if (strcmp(g_mode, "ctr") == 0) {
        uint64_t v = prince_encrypt(g_ctr_counter, g_K);
        g_ctr_counter++;
        return v;
    } else { // ofb
        g_ofb_reg = prince_encrypt(g_ofb_reg, g_K);
        return g_ofb_reg;
    }
}

static unsigned int genBits(void) {
    if (!g_have_low_word) {
        g_buf = next_block();
        g_have_low_word = 1;
        return (unsigned int)(g_buf >> 32); // high 32 bits first (big-endian convention)
    } else {
        g_have_low_word = 0;
        return (unsigned int)(g_buf & 0xFFFFFFFFu); // then low 32 bits
    }
}

int main(int argc, char **argv) {
    if (argc != 7) {
        fprintf(stderr, "Usage: %s <parc|ctr|ofb> <k0_hex> <k1_hex> <c0_hex> <f0_hex> <smallcrush|crush>\n", argv[0]);
        return 2;
    }
    strncpy(g_mode, argv[1], sizeof(g_mode)-1);
    g_k0 = strtoull(argv[2], NULL, 16);
    g_k1 = strtoull(argv[3], NULL, 16);
    uint64_t c0 = strtoull(argv[4], NULL, 16);
    uint64_t f0 = strtoull(argv[5], NULL, 16);
    const char *battery = argv[6];

    g_K.k0 = g_k0;
    g_K.k1 = g_k1;
    g_have_low_word = 0;

    if (strcmp(g_mode, "parc") == 0) {
        parc_init(&g_parc_state, g_k0, g_k1, c0, f0);
    } else if (strcmp(g_mode, "ctr") == 0) {
        g_ctr_counter = c0;
    } else if (strcmp(g_mode, "ofb") == 0) {
        g_ofb_reg = f0;
    } else {
        fprintf(stderr, "Unknown mode: %s\n", g_mode);
        return 2;
    }

    char label[64];
    snprintf(label, sizeof(label), "PARC-%s-k0=%016llx", g_mode, (unsigned long long)g_k0);
    unif01_Gen *gen = unif01_CreateExternGenBits(label, genBits);

    if (strcmp(battery, "smallcrush") == 0) {
        bbattery_SmallCrush(gen);
    } else if (strcmp(battery, "crush") == 0) {
        bbattery_Crush(gen);
    } else if (strcmp(battery, "bigcrush") == 0) {
        bbattery_BigCrush(gen);
    } else if (strcmp(battery, "targetedcrush") == 0) {
        // Targeted subset: the Crush sub-tests documented (TestU01
        // source, bbattery.c) as most sensitive to the linear/algebraic
        // structure a block-cipher-based CTR/counter construction can
        // leave behind -- the failure mode Lee et al. report for
        // IDEA/Blowfish-CTR despite clean NIST SP 800-22 results.
        // j2 indices below are 1-based positions within Crush's own
        // internal ++j2 sequence (confirmed against bbattery.c source,
        // not guessed): CollisionOver (3-10), BirthdaySpacings (11-17),
        // ClosePairs (18-20), ClosePairsBitMatch (21-22), LinearComp (71-72).
        int Rep[201] = {0}; // NDIM+1 = 201, per bbattery.c
        int targeted[] = {3,4,5,6,7,8,9,10, 11,12,13,14,15,16,17,
                           18,19,20, 21,22, 71,72};
        for (size_t t = 0; t < sizeof(targeted)/sizeof(targeted[0]); t++) {
            Rep[targeted[t]] = 1;
        }
        bbattery_RepeatCrush(gen, Rep);
    } else {
        fprintf(stderr, "Unknown battery: %s (expected smallcrush, crush, bigcrush, or targetedcrush)\n", battery);
        return 2;
    }

    unif01_DeleteExternGenBits(gen);
    return 0;
}
