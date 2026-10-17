// prince.c - PRINCE-64/128 encryption, decryption and alpha-reflection
// Author: W.A. Susantha Wijesinghe
// Email: susantha@wyb.ac.lk
// Date: 15/10/2026
// SPDX-License-Identifier: MIT

#include <stdio.h>
#include <stdint.h>
#include <stdbool.h>
#include <inttypes.h> // For portable printing of uint64_t (PRIx64)
#include "prince.h"


// --- Constants ---
static const uint8_t S[16] = {
    0xb, 0xf, 0x3, 0x2, 0xa, 0xc, 0x9, 0x1, 0x6, 0x7, 0x8, 0x0, 0xe, 0x5, 0xd, 0x4
};

static const uint8_t Sinv[16] = {
    0xb, 0x7, 0x3, 0x2, 0xf, 0xd, 0x8, 0x9, 0xa, 0x6, 0x4, 0x0, 0x5, 0xe, 0xc, 0x1
};

static const uint64_t RC[12] = {
    0x0000000000000000, 0x13198a2e03707344, 0xa4093822299f31d0,
    0x082efa98ec4e6c89, 0x452821e638d01377, 0xbe5466cf34e90c6c,
    0x7ef84f78fd955cb1, 0x85840851f1ac43aa, 0xc882d32f25323c54,
    0x64a51195e0e3610d, 0xd3b5a399ca0c2399, 0xc0ac29b7c97c50dd
};


static uint8_t mat_mult(const int M[4][4], uint8_t p) {
    uint8_t v[4]; // 4 1-bit values from the 4-bit nibble p
    for(int j = 0; j < 4; ++j) {
        v[j] = (p >> (3 - j)) & 1;
    }
    
    uint8_t y[4] = {0, 0, 0, 0};
    for (int i = 0; i < 4; ++i) {
        for (int j = 0; j < 4; ++j) {
            if (M[i][j]) {
                y[i] ^= v[j];
            }
        }
    }
    return (y[0] << 3) | (y[1] << 2) | (y[2] << 1) | y[3];
}

static void hat_m(int b, const uint8_t ps[4], uint8_t ys[4]) {
    static const int M0[4][4] = {{0,0,0,0}, {0,1,0,0}, {0,0,1,0}, {0,0,0,1}};
    static const int M1[4][4] = {{1,0,0,0}, {0,0,0,0}, {0,0,1,0}, {0,0,0,1}};
    static const int M2[4][4] = {{1,0,0,0}, {0,1,0,0}, {0,0,0,0}, {0,0,0,1}};
    static const int M3[4][4] = {{1,0,0,0}, {0,1,0,0}, {0,0,1,0}, {0,0,0,0}};
    
    const int (*ms[4])[4][4];
    if (b == 0) {
        ms[0] = &M0; ms[1] = &M1; ms[2] = &M2; ms[3] = &M3;
    } else {
        ms[0] = &M1; ms[1] = &M2; ms[2] = &M3; ms[3] = &M0;
    }
    
    ys[0] = ys[1] = ys[2] = ys[3] = 0;
    for (int i = 0; i < 4; ++i) {
        for (int j = 0; j < 4; ++j) {
            ys[i] ^= mat_mult(*ms[(i + j) % 4], ps[j]);
        }
    }
}


static void get_nibbles(uint64_t state, uint8_t nibbles[16]) {
    for (int i = 0; i < 16; ++i) {
        nibbles[i] = (state >> (60 - 4 * i)) & 0xF;
    }
}

static uint64_t set_state(const uint8_t nibbles[16]) {
    uint64_t state = 0;
    for (int i = 0; i < 16; ++i) {
        state |= (uint64_t)nibbles[i] << (60 - 4 * i);
    }
    return state;
}

static uint64_t s_layer(uint64_t state) {
    uint8_t nibbles[16];
    get_nibbles(state, nibbles);
    for (int i = 0; i < 16; ++i) nibbles[i] = S[nibbles[i]];
    return set_state(nibbles);
}

static uint64_t inv_s_layer(uint64_t state) {
    uint8_t nibbles[16];
    get_nibbles(state, nibbles);
    for (int i = 0; i < 16; ++i) nibbles[i] = Sinv[nibbles[i]];
    return set_state(nibbles);
}

static uint64_t mp_layer(uint64_t state) {
    uint8_t nibbles[16];
    get_nibbles(state, nibbles);
    
    uint8_t g0[4], g1[4], g2[4], g3[4];
    for(int i=0; i<4; ++i) {
        g0[i] = nibbles[i];
        g1[i] = nibbles[i+4];
        g2[i] = nibbles[i+8];
        g3[i] = nibbles[i+12];
    }
    
    uint8_t y0[4], y1[4], y2[4], y3[4];
    hat_m(0, g0, y0);
    hat_m(1, g1, y1);
    hat_m(1, g2, y2);
    hat_m(0, g3, y3);

    uint8_t out_nibbles[16];
    for(int i=0; i<4; ++i) {
        out_nibbles[i]    = y0[i];
        out_nibbles[i+4]  = y1[i];
        out_nibbles[i+8]  = y2[i];
        out_nibbles[i+12] = y3[i];
    }
    return set_state(out_nibbles);
}

static uint64_t shift_rows(uint64_t state) {
    uint8_t in[16], out[16];
    get_nibbles(state, in);
    static const int perm[16] = {0, 5, 10, 15, 4, 9, 14, 3, 8, 13, 2, 7, 12, 1, 6, 11};
    for(int i = 0; i < 16; ++i) out[i] = in[perm[i]];
    return set_state(out);
}

static uint64_t inv_shift_rows(uint64_t state) {
    uint8_t in[16], out[16];
    get_nibbles(state, in);
    static const int perm[16] = {0, 13, 10, 7, 4, 1, 14, 11, 8, 5, 2, 15, 12, 9, 6, 3};
    for(int i = 0; i < 16; ++i) out[i] = in[perm[i]];
    return set_state(out);
}

static uint64_t m_layer(uint64_t state) {
    return shift_rows(mp_layer(state));
}

static uint64_t inv_m_layer(uint64_t state) {
    return mp_layer(inv_shift_rows(state));
}

// --- Whitening-key derivation ---

static uint64_t rotr1_64(uint64_t x) {
    return (x >> 1) | (x << 63);
}

// k0' = (k0 >>> 1) XOR (k0 >> 63), per Borghoff et al.
uint64_t prince_k0_prime(uint64_t k0) {
    return rotr1_64(k0) ^ (k0 >> 63);
}

// --- Encryption Functions ---

uint64_t prince_encrypt(uint64_t plaintext, prince_key_t key) {
    uint64_t k0p = prince_k0_prime(key.k0);
    uint64_t state = plaintext ^ key.k0;

    state ^= key.k1;
    state ^= RC[0];
    for (int r = 1; r < 6; ++r) {
        state = s_layer(state);
        state = m_layer(state);
        state ^= RC[r];
        state ^= key.k1;
    }

    // Middle layer
    state = s_layer(state);
    state = mp_layer(state);
    state = inv_s_layer(state);

    for (int r = 6; r < 11; ++r) {
        state ^= key.k1;
        state ^= RC[r];
        state = inv_m_layer(state);
        state = inv_s_layer(state);
    }

    state ^= key.k1;
    state ^= RC[11];
    state ^= k0p;
    return state;
}

// --- Decryption Functions ---
uint64_t prince_decrypt(uint64_t ciphertext, prince_key_t key) {
    uint64_t k0p = prince_k0_prime(key.k0);
    uint64_t state = ciphertext ^ k0p;

    state ^= RC[11];
    state ^= key.k1;
    
    for (int r = 10; r > 5; --r) {
        state = s_layer(state);
        state = m_layer(state);
        state ^= key.k1;
        state ^= RC[r];
    }
    
    state = s_layer(state);
    state = mp_layer(state);
    state = inv_s_layer(state);

    for (int r = 5; r > 0; --r) {
        state ^= key.k1;
        state ^= RC[r];
        state = inv_m_layer(state);
        state = inv_s_layer(state);
    }
    
    state ^= RC[0];
    state ^= key.k1;
    state ^= key.k0;
    return state;
}

// --- Alpha-reflection ---

// PRINCE alpha-reflection: computes D_K(plaintext) for K = k0||k1 by running
// the SAME forward-encryption datapath under the reflected key material, per
// Borghoff et al.:
//
//     PRINCE^-1_{k0||k0'||k1}(P) = PRINCE_{k0'||k0||(k1 XOR alpha)}(P)
//
// i.e. pre-whitening key k0', post-whitening key k0 (unmodified, swapped
// relative to the forward direction), core key k1 XOR alpha. Matches
// python/prince.py's prince_reflect_encrypt.
//
// For any (k0, k1, plaintext):
//   prince_reflect_encrypt(plaintext, k0, k1) == prince_decrypt(plaintext, (prince_key_t){k0, k1}).
uint64_t prince_reflect_encrypt(uint64_t plaintext, uint64_t k0, uint64_t k1) {
    uint64_t k_pre  = prince_k0_prime(k0);
    uint64_t k_core = k1 ^ RC[11]; // RC[11] == alpha
    uint64_t k_post = k0;

    uint64_t state = plaintext ^ k_pre;
    state ^= k_core;
    state ^= RC[0];
    for (int r = 1; r < 6; ++r) {
        state = s_layer(state);
        state = m_layer(state);
        state ^= RC[r];
        state ^= k_core;
    }

    state = s_layer(state);
    state = mp_layer(state);
    state = inv_s_layer(state);

    for (int r = 6; r < 11; ++r) {
        state ^= k_core;
        state ^= RC[r];
        state = inv_m_layer(state);
        state = inv_s_layer(state);
    }

    state ^= k_core;
    state ^= RC[11];
    state ^= k_post;
    return state;
}
