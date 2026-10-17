# prince.py - PRINCE-64/128 encryption, decryption and alpha-reflection
# Author: W.A. Susantha Wijesinghe
# Email: susantha@wyb.ac.lk
# Date: 15/10/2026
# SPDX-License-Identifier: MIT

# S-box and inverse S-box
S = [0xb, 0xf, 0x3, 0x2, 0xa, 0xc, 0x9, 0x1, 0x6, 0x7, 0x8, 0x0, 0xe, 0x5, 0xd, 0x4]
Sinv = [0] * 16
for i in range(16):
    Sinv[S[i]] = i

# Round constants
RC = [
    0x0000000000000000,
    0x13198a2e03707344,
    0xa4093822299f31d0,
    0x082efa98ec4e6c89,
    0x452821e638d01377,
    0xbe5466cf34e90c6c,
    0x7ef84f78fd955cb1,
    0x85840851f1ac43aa,
    0xc882d32f25323c54,
    0x64a51195e0e3610d,
    0xd3b5a399ca0c2399,
    0xc0ac29b7c97c50dd,
]

# Matrix definitions for linear layer
M0 = [[0, 0, 0, 0], [0, 1, 0, 0], [0, 0, 1, 0], [0, 0, 0, 1]]
M1 = [[1, 0, 0, 0], [0, 0, 0, 0], [0, 0, 1, 0], [0, 0, 0, 1]]
M2 = [[1, 0, 0, 0], [0, 1, 0, 0], [0, 0, 0, 0], [0, 0, 0, 1]]
M3 = [[1, 0, 0, 0], [0, 1, 0, 0], [0, 0, 1, 0], [0, 0, 0, 0]]

def mat_mult(M, p):
    v = [(p >> j) & 1 for j in range(3, -1, -1)]
    y = [0] * 4
    for i in range(4):
        for j in range(4):
            if M[i][j]:
                y[i] ^= v[j]
    return (y[0] << 3) | (y[1] << 2) | (y[2] << 1) | y[3]

def hat_m(b, ps):
    ms = [M0, M1, M2, M3] if b == 0 else [M1, M2, M3, M0]
    ys = [0] * 4
    for i in range(4):
        for j in range(4):
            ys[i] ^= mat_mult(ms[(i + j) % 4], ps[j])
    return ys

def get_nibbles(state):
    return [(state >> (60 - 4 * i)) & 0xF for i in range(16)]

def set_state(nibbles):
    state = 0
    for i in range(16):
        state |= (nibbles[i] << (60 - 4 * i))
    return state

def s_layer(state):
    return set_state([S[n] for n in get_nibbles(state)])

def inv_s_layer(state):
    return set_state([Sinv[n] for n in get_nibbles(state)])

def shift_rows(state):
    nibbles = get_nibbles(state)
    perm = [0, 5, 10, 15, 4, 9, 14, 3, 8, 13, 2, 7, 12, 1, 6, 11]
    return set_state([nibbles[p] for p in perm])

def inv_shift_rows(state):
    nibbles = get_nibbles(state)
    perm = [0, 13, 10, 7, 4, 1, 14, 11, 8, 5, 2, 15, 12, 9, 6, 3]
    return set_state([nibbles[p] for p in perm])

def mp_layer(state):
    nibbles = get_nibbles(state)
    g0, g1, g2, g3 = nibbles[0:4], nibbles[4:8], nibbles[8:12], nibbles[12:16]
    y0 = hat_m(0, g0)
    y1 = hat_m(1, g1)
    y2 = hat_m(1, g2)
    y3 = hat_m(0, g3)
    return set_state(y0 + y1 + y2 + y3)

def m_layer(state):
    return shift_rows(mp_layer(state))

def inv_m_layer(state):
    return mp_layer(inv_shift_rows(state))

MASK64 = 0xffffffffffffffff
ALPHA = RC[11]  # 0xc0ac29b7c97c50dd

def rotr1_64(x):
    """64-bit rotate-right by 1."""
    x &= MASK64
    return ((x >> 1) | ((x & 1) << 63)) & MASK64

def k0_prime(k0):
    """Borghoff et al. whitening-key derivation: k0' = (k0 >>> 1) XOR (k0 >> 63)."""
    return rotr1_64(k0) ^ (k0 >> 63)

def prince_encrypt(plaintext, key):
    k0 = key >> 64
    k1 = key & 0xffffffffffffffff
    k0p = k0_prime(k0)
    state = plaintext ^ k0
    state ^= k1
    state ^= RC[0]
    for r in range(1, 6):
        state = s_layer(state)
        state = m_layer(state)
        state ^= RC[r]
        state ^= k1
    state = s_layer(state)
    state = mp_layer(state)
    state = inv_s_layer(state)
    for r in range(6, 11):
        state ^= k1
        state ^= RC[r]
        state = inv_m_layer(state)
        state = inv_s_layer(state)
    state ^= k1
    state ^= RC[11]
    state ^= k0p
    return state

def prince_decrypt(ciphertext, key):
    """
    Decrypts a 64-bit ciphertext using a 128-bit key.
    This function is the exact mathematical inverse of the prince_encrypt function.
    """
    k0 = key >> 64
    k1 = key & 0xffffffffffffffff
    k0p = k0_prime(k0)

    # 1. Reverse the final XOR operations from encryption
    state = ciphertext ^ k0p
    state ^= RC[11]
    state ^= k1

    # 2. Reverse the "backward" rounds (encryption rounds 6-10)
    for r in range(10, 5, -1):
        state = s_layer(state)
        state = m_layer(state)
        state ^= k1
        state ^= RC[r]

    # 3. Reverse the middle layer (M_prime is its own inverse)
    state = s_layer(state)
    state = mp_layer(state)
    state = inv_s_layer(state)

    # 4. Reverse the "forward" rounds (encryption rounds 1-5)
    for r in range(5, 0, -1):
        state ^= k1
        state ^= RC[r]
        state = inv_m_layer(state)
        state = inv_s_layer(state)

    # 5. Reverse the initial XOR operations to retrieve the plaintext
    state ^= RC[0]
    state ^= k1
    state ^= k0
    return state

def prince_reflect_encrypt(plaintext, k0, k1):
    """PRINCE alpha-reflection: computes D_K(plaintext) for K = k0||k1 by
    running the SAME forward-encryption datapath under the reflected key
    material, per Borghoff et al.:

        PRINCE^-1_{k0||k0'||k1}(P) = PRINCE_{k0'||k0||(k1 XOR alpha)}(P)

    i.e. pre-whitening key k0', post-whitening key k0 (unmodified, swapped
    relative to the forward direction), core key k1 XOR alpha.

    For any (k0, k1, plaintext): prince_reflect_encrypt(plaintext, k0, k1)
    == prince_decrypt(plaintext, (k0 << 64) | k1).
    """
    k_pre = k0_prime(k0)
    k_core = k1 ^ ALPHA
    k_post = k0

    state = plaintext ^ k_pre
    state ^= k_core
    state ^= RC[0]
    for r in range(1, 6):
        state = s_layer(state)
        state = m_layer(state)
        state ^= RC[r]
        state ^= k_core
    state = s_layer(state)
    state = mp_layer(state)
    state = inv_s_layer(state)
    for r in range(6, 11):
        state ^= k_core
        state ^= RC[r]
        state = inv_m_layer(state)
        state = inv_s_layer(state)
    state ^= k_core
    state ^= RC[11]
    state ^= k_post
    return state

# Base-cipher test vectors (plaintext, key (128-bit as k0 || k1), expected ciphertext)
test_vectors = [
    (0x0000000000000000, 0x00000000000000000000000000000000, 0x818665aa0d02dfda),
    (0xffffffffffffffff, 0x00000000000000000000000000000000, 0x604ae6ca03c20ada),
    (0x0000000000000000, 0xffffffffffffffff0000000000000000, 0x9fb51935fc3df524),
    (0x0000000000000000, 0x0000000000000000ffffffffffffffff, 0x78a54cbe737bb7ef),
    (0x0123456789abcdef, 0x0000000000000000fedcba9876543210, 0xae25ad3ca8fa9ccf),
]

# --- Verification ---
all_pass = True
print("--- Verifying PRINCE Implementation ---")
for i, (pt, key, expected_ct) in enumerate(test_vectors):
    # Test 1: Encryption
    computed_ct = prince_encrypt(pt, key)
    if computed_ct != expected_ct:
        all_pass = False
        print(f"FAIL [Vector {i} Encryption]:")
        print(f"  - Plaintext: {hex(pt)}, Key: {hex(key)}")
        print(f"  - Computed:  {hex(computed_ct)}")
        print(f"  - Expected:  {hex(expected_ct)}")
    else:
        print(f"PASS [Vector {i} Encryption]")

    # Test 2: Decryption
    decrypted_pt = prince_decrypt(computed_ct, key)
    if decrypted_pt != pt:
        all_pass = False
        print(f"FAIL [Vector {i} Decryption]:")
        print(f"  - Ciphertext: {hex(computed_ct)}, Key: {hex(key)}")
        print(f"  - Decrypted:  {hex(decrypted_pt)}")
        print(f"  - Expected:   {hex(pt)}")
    else:
        print(f"PASS [Vector {i} Decryption]")
    print("-" * 20)

print("\n--- Verification Summary ---")
if all_pass:
    print("All test vectors passed successfully for both encryption and decryption.")
else:
    print("Some tests failed.")