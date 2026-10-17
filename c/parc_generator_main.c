// parc_generator_main.c - PRINCE self-test and PARC example program
// Author: W.A. Susantha Wijesinghe
// Email: susantha@wyb.ac.lk
// Date: 15/10/2026
// SPDX-License-Identifier: MIT

#include <stdio.h>
#include <stdint.h>
#include <inttypes.h>
#include "prince.h"
#include "parc_generator.h"

int main() {
    printf("PARC Generator - Reference Implementation\n");
    printf("==================================================\n");
    
    // --- Test PRINCE cipher ---
    printf("\n--- Verifying PRINCE Implementation ---\n");
    
    // Test vectors: {plaintext, k0, k1, expected_ciphertext}
    struct {
        uint64_t pt, k0, k1, ct;
    } vectors[] = {
        {0x0000000000000000ULL, 0x0000000000000000ULL, 0x0000000000000000ULL, 0x818665aa0d02dfdaULL},
        {0xffffffffffffffffULL, 0x0000000000000000ULL, 0x0000000000000000ULL, 0x604ae6ca03c20adaULL},
        {0x0000000000000000ULL, 0xffffffffffffffffULL, 0x0000000000000000ULL, 0x9fb51935fc3df524ULL},
        {0x0000000000000000ULL, 0x0000000000000000ULL, 0xffffffffffffffffULL, 0x78a54cbe737bb7efULL},
        {0x0123456789abcdefULL, 0x0000000000000000ULL, 0xfedcba9876543210ULL, 0xae25ad3ca8fa9ccfULL},
    };
    
    int all_pass = 1;
    for (int i = 0; i < 5; i++) {
        prince_key_t key = {vectors[i].k0, vectors[i].k1};
        
        // Test encryption
        uint64_t computed = prince_encrypt(vectors[i].pt, key);
        if (computed == vectors[i].ct) {
            printf("PASS [Vector %d Encryption]\n", i);
        } else {
            printf("FAIL [Vector %d Encryption]\n", i);
            printf("  Expected: 0x%016" PRIx64 "\n", vectors[i].ct);
            printf("  Got:      0x%016" PRIx64 "\n", computed);
            all_pass = 0;
        }
        
        // Test decryption
        uint64_t decrypted = prince_decrypt(computed, key);
        if (decrypted == vectors[i].pt) {
            printf("PASS [Vector %d Decryption]\n", i);
        } else {
            printf("FAIL [Vector %d Decryption]\n", i);
            printf("  Expected: 0x%016" PRIx64 "\n", vectors[i].pt);
            printf("  Got:      0x%016" PRIx64 "\n", decrypted);
            all_pass = 0;
        }
        printf("--------------------\n");
    }
    
    if (all_pass) {
        printf("\nAll test vectors passed successfully.\n");
    } else {
        printf("\nSome tests failed.\n");
        return 1;
    }
    
    // --- Test PARC Generator ---
    printf("\n==================================================\n");
    printf("PARC Generator - Example Usage\n");
    printf("==================================================\n");
    
    // Initialize with test key
    uint64_t K0 = 0x0000000000000000ULL;
    uint64_t K1 = 0xfedcba9876543210ULL;
    
    printf("\nMaster Key K: 0x%016" PRIx64 "%016" PRIx64 "\n", K0, K1);
    
    parc_state_t gen;
    parc_init(&gen, K0, K1, 0, 0);
    
    parc_state_info_t info;
    parc_get_state(&gen, &info);
    printf("Reflected Key K': 0x%016" PRIx64 "%016" PRIx64 "\n", info.k0_prime, info.k1);
    printf("Alpha constant: 0xC0AC29B7C97C50DD\n");
    
    // Generate first 10 blocks
    printf("\nFirst 10 output blocks:\n");
    printf("--------------------------------------------------\n");
    for (int i = 0; i < 10; i++) {
        uint64_t output = parc_next_block(&gen);
        printf("Block %2d: 0x%016" PRIx64 "\n", i, output);
    }
    
    // Demonstrate byte generation
    printf("\n==================================================\n");
    printf("Generating 32 bytes:\n");
    parc_reset(&gen, 0, 0);
    
    uint8_t bytes[32];
    parc_generate_bytes(&gen, bytes, 32);
    
    printf("Hex: ");
    for (int i = 0; i < 32; i++) {
        printf("%02x", bytes[i]);
    }
    printf("\n");
    
    // Verify deterministic behavior
    printf("\n==================================================\n");
    printf("Verifying deterministic generation:\n");
    
    parc_state_t gen1, gen2;
    parc_init(&gen1, K0, K1, 0, 0);
    parc_init(&gen2, K0, K1, 0, 0);
    
    int match = 1;
    for (int i = 0; i < 100; i++) {
        if (parc_next_block(&gen1) != parc_next_block(&gen2)) {
            match = 0;
            break;
        }
    }
    
    printf("100 blocks match: %s\n", match ? "true" : "false");
    
    printf("\n==================================================\n");
    printf("PARC generator ready for use\n");
    
    return 0;
}