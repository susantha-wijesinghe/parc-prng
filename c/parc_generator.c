// parc_generator.c - PARC generator, C reference model
// Author: W.A. Susantha Wijesinghe
// Email: susantha@wyb.ac.lk
// Date: 15/10/2026
// SPDX-License-Identifier: MIT

#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include "prince.h"
#include "parc_generator.h"

// PRINCE alpha constant for reflection
static const uint64_t ALPHA = 0xC0AC29B7C97C50DDULL;

void parc_init(parc_state_t* state, uint64_t k0, uint64_t k1,
               uint64_t counter_init, uint64_t feedback_init) {
    // Store master key components
    state->k0 = k0;
    state->k1 = k1;

    // Construct master key K
    state->K.k0 = k0;
    state->K.k1 = k1;

    // K_prime holds the reflected branch's key material for display only
    // (parc_get_state): K_prime.k0 = k0' (pre-whitening key), K_prime.k1 =
    // k1^alpha (core key). r_i itself is computed in parc_next_block by
    // prince_reflect_encrypt(C_i, k0, k1).
    state->K_prime.k0 = prince_k0_prime(k0);
    state->K_prime.k1 = k1 ^ ALPHA;

    // Initialize state
    state->counter = counter_init;
    state->feedback = feedback_init;
    
    // Reset block counter
    state->blocks_generated = 0;
}

uint64_t parc_next_block(parc_state_t* state) {
    // Step 1: Evaluate counter under the forward key, and via the
    // alpha-reflection relation (r_i = D_K(C_i), true PRINCE decryption)
    uint64_t f_i = prince_encrypt(state->counter, state->K);
    uint64_t r_i = prince_reflect_encrypt(state->counter, state->k0, state->k1);

    // Step 2: Generate output by XORing f_i with previous feedback (Algorithm 1, line 4)
    uint64_t output = f_i ^ state->feedback;
    
    // Step 3: Update feedback state (Algorithm 1, line 5)
    state->feedback = r_i ^ output;
    
    // Step 4: Increment counter mod 2^64 (Algorithm 1, line 6)
    state->counter++;
    
    // Track generation count
    state->blocks_generated++;
    
    return output;
}

void parc_generate_bytes(parc_state_t* state, uint8_t* output, size_t num_bytes) {
    size_t bytes_written = 0;
    
    // Generate full 64-bit blocks
    size_t full_blocks = num_bytes / 8;
    for (size_t i = 0; i < full_blocks; i++) {
        uint64_t block = parc_next_block(state);
        
        // Write block in big-endian byte order
        for (int j = 0; j < 8; j++) {
            output[bytes_written++] = (block >> (56 - 8*j)) & 0xFF;
        }
    }
    
    // Generate remaining partial block if needed
    size_t remaining = num_bytes % 8;
    if (remaining > 0) {
        uint64_t block = parc_next_block(state);
        
        // Write only the required bytes
        for (size_t j = 0; j < remaining; j++) {
            output[bytes_written++] = (block >> (56 - 8*j)) & 0xFF;
        }
    }
}

void parc_reset(parc_state_t* state, uint64_t counter_init, uint64_t feedback_init) {
    state->counter = counter_init;
    state->feedback = feedback_init;
    state->blocks_generated = 0;
}

void parc_get_state(const parc_state_t* state, parc_state_info_t* info) {
    info->counter = state->counter;
    info->feedback = state->feedback;
    info->blocks_generated = state->blocks_generated;
    info->k0 = state->k0;
    info->k1 = state->k1;
    info->k0_prime = state->K_prime.k0;
}