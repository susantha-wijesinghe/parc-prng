// test_prince.c - PRINCE encryption/decryption self-test
// Author: W.A. Susantha Wijesinghe
// Email: susantha@wyb.ac.lk
// Date: 15/10/2026
// SPDX-License-Identifier: MIT

#include<stdio.h>
#include <stdint.h>
#include <stdbool.h>
#include <inttypes.h> // For portable printing of uint64_t (PRIx64)
#include "prince.h"

// --- Verification ---
int main() {
    typedef struct {
        uint64_t pt;
        prince_key_t key;
        uint64_t ct;
    } test_vector_t;

    test_vector_t test_vectors[] = {
        {0x0000000000000000, {0x0000000000000000, 0x0000000000000000}, 0x818665aa0d02dfda},
        {0xffffffffffffffff, {0x0000000000000000, 0x0000000000000000}, 0x604ae6ca03c20ada},
        {0x0000000000000000, {0xffffffffffffffff, 0x0000000000000000}, 0x9fb51935fc3df524},
        {0x0000000000000000, {0x0000000000000000, 0xffffffffffffffff}, 0x78a54cbe737bb7ef},
        {0x0123456789abcdef, {0x0000000000000000, 0xfedcba9876543210}, 0xae25ad3ca8fa9ccf},
    };
    int num_tests = sizeof(test_vectors) / sizeof(test_vector_t);
    bool all_pass = true;

    printf("--- Verifying PRINCE Implementation ---\n");

    for (int i = 0; i < num_tests; ++i) {
        test_vector_t v = test_vectors[i];
        
        uint64_t computed_ct = prince_encrypt(v.pt, v.key);
        if (computed_ct == v.ct) {
            printf("PASS [Vector %d Encryption]\n", i);
        } else {
            all_pass = false;
            printf("FAIL [Vector %d Encryption]:\n", i);
            printf("  - Plaintext: 0x%016" PRIx64 ", Key0: 0x%016" PRIx64 ", Key1: 0x%016" PRIx64 "\n", v.pt, v.key.k0, v.key.k1);
            printf("  - Computed:  0x%016" PRIx64 "\n", computed_ct);
            printf("  - Expected:  0x%016" PRIx64 "\n", v.ct);
        }

        uint64_t decrypted_pt = prince_decrypt(computed_ct, v.key);
        if (decrypted_pt == v.pt) {
            printf("PASS [Vector %d Decryption]\n", i);
        } else {
            all_pass = false;
            printf("FAIL [Vector %d Decryption]:\n", i);
            printf("  - Ciphertext: 0x%016" PRIx64 "\n", computed_ct);
            printf("  - Decrypted:  0x%016" PRIx64 "\n", decrypted_pt);
            printf("  - Expected:   0x%016" PRIx64 "\n", v.pt);
        }
        printf("--------------------\n");
    }

    printf("\n--- Verification Summary ---\n");
    if (all_pass) {
        printf("All test vectors passed successfully for both encryption and decryption.\n");
    } else {
        printf("Some tests failed.\n");
    }

    return all_pass ? 0 : 1;
}