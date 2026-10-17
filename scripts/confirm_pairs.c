// confirm_pairs.c - serial-model confirmation of collision pairs
// Author: W.A. Susantha Wijesinghe
// Email: susantha@wyb.ac.lk
// Date: 15/10/2026
// SPDX-License-Identifier: MIT
//
// Independent confirmation of collision pairs reported by
// collision_gen's finalizeidx, using the SERIAL reference model
// (parc_init/parc_next_block from ../c/parc_generator.c -- the same
// functions nist_stream_gen.c uses) rather than the parallel harness.
//
// For each target index, finds the nearest retained segment checkpoint
// at or before it (from segment_checkpoints.csv, which records
// (blocks_done, feedback_state_hex) after every segment of a runidx
// run), reconstructs the generator's state at that checkpoint via
// parc_init, and walks forward serially to the target index -- this
// costs at most one segment's worth of serial steps, not a full
// re-run from block 0.
//
// Usage:
//   confirm_pairs <k0hex> <k1hex> <c0hex> <f0hex> <segment_checkpoints.csv> <pairs.csv>
//
// pairs.csv columns: index_i,index_j,counter_i,counter_j,distance,value_hex
// (the format collision_gen finalizeidx writes).
//
// Prints one PASS/FAIL line per index confirmed (two per pair: i and j).

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include "../c/prince.h"
#include "../c/parc_generator.h"

typedef struct { uint64_t blocks_done; uint64_t feedback_state; } ckpt_row_t;

static ckpt_row_t *load_checkpoints(const char *path, size_t *count_out) {
    FILE *f = fopen(path, "r");
    if (!f) { fprintf(stderr, "cannot open %s\n", path); exit(1); }
    size_t cap = 1024, n = 0;
    ckpt_row_t *rows = malloc(cap * sizeof(ckpt_row_t));
    char line[256];
    while (fgets(line, sizeof(line), f)) {
        unsigned long long bd, fb;
        if (sscanf(line, "%llu,%llx", &bd, &fb) == 2) {
            if (n == cap) { cap *= 2; rows = realloc(rows, cap * sizeof(ckpt_row_t)); }
            rows[n].blocks_done = bd;
            rows[n].feedback_state = fb;
            n++;
        }
    }
    fclose(f);
    *count_out = n;
    return rows;
}

/* Nearest checkpoint with blocks_done <= target_index. blocks_done=0 (the
   implicit start state, f0) is always a valid fallback if no segment
   checkpoint qualifies. */
static int find_checkpoint_le(ckpt_row_t *rows, size_t n, uint64_t target_index, uint64_t *out_bd, uint64_t *out_fb) {
    int found = 0;
    uint64_t best_bd = 0;
    uint64_t best_fb = 0; /* overwritten by caller with real f0 if no row qualifies */
    for (size_t i = 0; i < n; i++) {
        if (rows[i].blocks_done <= target_index && rows[i].blocks_done >= best_bd) {
            best_bd = rows[i].blocks_done;
            best_fb = rows[i].feedback_state;
            found = 1;
        }
    }
    *out_bd = best_bd;
    *out_fb = best_fb;
    return found;
}

static int confirm_index(uint64_t k0, uint64_t k1, uint64_t c0, uint64_t f0,
                          ckpt_row_t *rows, size_t nrows, uint64_t target_index,
                          uint64_t expected_value) {
    uint64_t start_bd = 0, start_fb = f0;
    int have_ckpt = find_checkpoint_le(rows, nrows, target_index, &start_bd, &start_fb);
    if (!have_ckpt) { start_bd = 0; start_fb = f0; }

    parc_state_t state;
    parc_init(&state, k0, k1, c0 + start_bd, start_fb);

    uint64_t steps = target_index - start_bd + 1;
    uint64_t out = 0;
    for (uint64_t s = 0; s < steps; s++) {
        out = parc_next_block(&state);
    }
    int ok = (out == expected_value);
    printf("  index=%llu start_checkpoint_blocks_done=%llu steps_walked=%llu "
           "recomputed=%016llx expected=%016llx %s\n",
           (unsigned long long)target_index, (unsigned long long)start_bd,
           (unsigned long long)steps, (unsigned long long)out,
           (unsigned long long)expected_value, ok ? "PASS" : "FAIL");
    return ok;
}

int main(int argc, char **argv) {
    if (argc != 7) {
        fprintf(stderr, "Usage: %s <k0hex> <k1hex> <c0hex> <f0hex> <segment_checkpoints.csv> <pairs.csv>\n", argv[0]);
        return 2;
    }
    uint64_t k0 = strtoull(argv[1], NULL, 16);
    uint64_t k1 = strtoull(argv[2], NULL, 16);
    uint64_t c0 = strtoull(argv[3], NULL, 16);
    uint64_t f0 = strtoull(argv[4], NULL, 16);
    size_t nrows;
    ckpt_row_t *rows = load_checkpoints(argv[5], &nrows);
    fprintf(stderr, "loaded %zu segment checkpoints\n", nrows);

    FILE *pf = fopen(argv[6], "r");
    if (!pf) { fprintf(stderr, "cannot open %s\n", argv[6]); return 1; }
    char line[512];
    int pair_num = 0, all_pass = 1;
    /* skip header */
    if (!fgets(line, sizeof(line), pf)) { fprintf(stderr, "empty pairs file\n"); return 1; }
    while (fgets(line, sizeof(line), pf)) {
        unsigned long long idx_i, idx_j, dist;
        char value_hex[32];
        /* index_i,index_j,counter_i,counter_j,distance,value_hex -- skip counter fields */
        if (sscanf(line, "%llu,%llu,%*[^,],%*[^,],%llu,%31[0-9a-fA-F]", &idx_i, &idx_j, &dist, value_hex) != 4) {
            fprintf(stderr, "could not parse line: %s", line);
            continue;
        }
        uint64_t value = strtoull(value_hex, NULL, 16);
        pair_num++;
        printf("pair %d: i=%llu j=%llu distance=%llu value=%s\n", pair_num, idx_i, idx_j, dist, value_hex);
        int ok_i = confirm_index(k0, k1, c0, f0, rows, nrows, idx_i, value);
        int ok_j = confirm_index(k0, k1, c0, f0, rows, nrows, idx_j, value);
        if (!ok_i || !ok_j) all_pass = 0;
    }
    fclose(pf);
    free(rows);
    printf(all_pass ? "ALL PAIRS CONFIRMED\n" : "SOME PAIRS FAILED CONFIRMATION\n");
    return all_pass ? 0 : 1;
}
