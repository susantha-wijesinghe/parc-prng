// prince.h - PRINCE-64/128 cipher interface
// Author: W.A. Susantha Wijesinghe
// Email: susantha@wyb.ac.lk
// Date: 15/10/2026
// SPDX-License-Identifier: MIT

#ifndef PRINCE_H
#define PRINCE_H

#include <stdint.h>

// Structure to hold the 128-bit key
typedef struct {
    uint64_t k0;
    uint64_t k1;
} prince_key_t;

// Function prototypes for the cipher
uint64_t prince_encrypt(uint64_t plaintext, prince_key_t key);
uint64_t prince_decrypt(uint64_t ciphertext, prince_key_t key);

// k0' = (k0 >>> 1) XOR (k0 >> 63) whitening-key derivation (Borghoff et al.)
uint64_t prince_k0_prime(uint64_t k0);

// Alpha-reflection: prince_reflect_encrypt(P, k0, k1) == prince_decrypt(P, {k0, k1})
uint64_t prince_reflect_encrypt(uint64_t plaintext, uint64_t k0, uint64_t k1);

#endif // PRINCE_H