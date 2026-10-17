# parc_generator.py - PARC generator, Python reference model
# Author: W.A. Susantha Wijesinghe
# Email: susantha@wyb.ac.lk
# Date: 15/10/2026
# SPDX-License-Identifier: MIT

from prince import prince_encrypt, prince_reflect_encrypt, k0_prime, ALPHA

class PARCGenerator:
    """
    PARC Pseudo-Random Number Generator

    Algorithm:
        For each iteration i:
            f_i = Enc(K, C_i)
            r_i = D_K(C_i)          [PRINCE alpha-reflection, see below]
            O_i = f_i ⊕ F_{i-1}
            F_i = r_i ⊕ O_i
            C_{i+1} = C_i + 1 mod 2^64

    Where:
        K = (k0, k1) is the 128-bit master key
        α = 0xC0AC29B7C97C50DD (PRINCE alpha constant)
        C_i is the 64-bit counter
        F_i is the 64-bit feedback state

    r_i is computed via the alpha-reflection relation (Borghoff et al.):
        PRINCE^-1_{k0||k0'||k1}(P) = PRINCE_{k0'||k0||(k1 XOR alpha)}(P)
    i.e. the forward-encryption datapath run with pre-whitening key k0',
    post-whitening key k0, and core key k1 XOR alpha, so r_i is PRINCE
    decryption of C_i under K.
    """

    # PRINCE alpha constant for reflection (re-exported from prince module)
    ALPHA = ALPHA

    def __init__(self, key, counter_init=0, feedback_init=0):
        """
        Initialize PARC generator

        Args:
            key: 128-bit master key as integer (k0 || k1)
            counter_init: Initial 64-bit counter value (default: 0)
            feedback_init: Initial 64-bit feedback value (default: 0)
        """
        # Extract k0 (upper 64 bits) and k1 (lower 64 bits)
        self.k0 = (key >> 64) & 0xFFFFFFFFFFFFFFFF
        self.k1 = key & 0xFFFFFFFFFFFFFFFF

        # The reflected branch calls prince_reflect_encrypt(C_i, k0, k1),
        # which derives k0' and k1^alpha internally. k0_prime_ is kept
        # for display only.
        self.K = key  # K = (k0, k1)
        self.k0_prime_ = k0_prime(self.k0)

        # Initialize state
        self.counter = counter_init & 0xFFFFFFFFFFFFFFFF
        self.feedback = feedback_init & 0xFFFFFFFFFFFFFFFF

        # Track number of blocks generated
        self.blocks_generated = 0
    
    def next_block(self):
        """
        Generate next 64-bit output block
        
        Returns:
            64-bit output block O_i as integer
        """
        # Step 1: Evaluate counter under the forward key, and via the
        # alpha-reflection relation (r_i = D_K(C_i), true PRINCE decryption)
        f_i = prince_encrypt(self.counter, self.K)
        r_i = prince_reflect_encrypt(self.counter, self.k0, self.k1)

        # Step 2: Generate output by XORing f_i with previous feedback
        output = f_i ^ self.feedback
        
        # Step 3: Update feedback state
        self.feedback = r_i ^ output
        
        # Step 4: Increment counter (mod 2^64)
        self.counter = (self.counter + 1) & 0xFFFFFFFFFFFFFFFF
        
        # Track generation count
        self.blocks_generated += 1
        
        return output
    
    def generate_bytes(self, num_bytes):
        """
        Generate specified number of bytes
        
        Args:
            num_bytes: Number of bytes to generate
            
        Returns:
            bytes object containing generated data
        """
        result = bytearray()
        
        # Generate full 64-bit blocks
        full_blocks = num_bytes // 8
        for _ in range(full_blocks):
            block = self.next_block()
            result.extend(block.to_bytes(8, byteorder='big'))
        
        # Generate remaining partial block if needed
        remaining = num_bytes % 8
        if remaining > 0:
            block = self.next_block()
            result.extend(block.to_bytes(8, byteorder='big')[:remaining])
        
        return bytes(result)
    
    def reset(self, counter_init=0, feedback_init=0):
        """
        Reset generator state
        
        Args:
            counter_init: New counter value (default: 0)
            feedback_init: New feedback value (default: 0)
        """
        self.counter = counter_init & 0xFFFFFFFFFFFFFFFF
        self.feedback = feedback_init & 0xFFFFFFFFFFFFFFFF
        self.blocks_generated = 0


# Dual-core parallel implementation (Algorithm 1 of the paper)
class PARCGeneratorDualCore(PARCGenerator):
    """
    Dual-core PARC implementation
    
    Evaluates f_i and r_i in parallel (conceptually)
    Identical output to single-core but models parallel hardware architecture
    """
    
    def next_block(self):
        """
        Generate next block with dual-core evaluation
        Note: Python executes sequentially, but this models the parallel architecture
        """
        # Parallel evaluation (in hardware)
        f_i = prince_encrypt(self.counter, self.K)
        r_i = prince_reflect_encrypt(self.counter, self.k0, self.k1)

        # Sequential feedback mixing
        output = f_i ^ self.feedback
        self.feedback = r_i ^ output
        self.counter = (self.counter + 1) & 0xFFFFFFFFFFFFFFFF
        self.blocks_generated += 1
        
        return output


# Convenience function for quick generation
def parc_generate(key, num_blocks, counter_init=0, feedback_init=0):
    """
    Generate PARC output blocks
    
    Args:
        key: 128-bit master key as integer
        num_blocks: Number of 64-bit blocks to generate
        counter_init: Initial counter (default: 0)
        feedback_init: Initial feedback (default: 0)
        
    Returns:
        List of 64-bit output blocks
    """
    gen = PARCGenerator(key, counter_init, feedback_init)
    return [gen.next_block() for _ in range(num_blocks)]


if __name__ == "__main__":
    # Example usage and basic test
    print("PARC Generator - Reference Implementation")
    print("=" * 50)
    
    # Test with standard key
    KEY = 0x0000000000000000FEDCBA9876543210
    
    print(f"\nMaster Key K: 0x{KEY:032X}")
    
    # Initialize generator
    gen = PARCGenerator(KEY)
    
    print(f"Reflected key material: k0'=0x{gen.k0_prime_:016X}  "
          f"k0=0x{gen.k0:016X} (post-whitening)  "
          f"k1^alpha=0x{gen.k1 ^ PARCGenerator.ALPHA:016X} (core)")
    print(f"Alpha constant: 0x{PARCGenerator.ALPHA:016X}")
    
    # Generate first 10 blocks
    print("\nFirst 10 output blocks:")
    print("-" * 50)
    for i in range(10):
        output = gen.next_block()
        print(f"Block {i:2d}: 0x{output:016X}")
    
    # Demonstrate byte generation
    print("\n" + "=" * 50)
    print("Generating 32 bytes:")
    gen.reset()  # Reset to same initial state
    data = gen.generate_bytes(32)
    print(f"Hex: {data.hex()}")
    
    # Verify deterministic behavior
    print("\n" + "=" * 50)
    print("Verifying deterministic generation:")
    gen1 = PARCGenerator(KEY, counter_init=0, feedback_init=0)
    gen2 = PARCGenerator(KEY, counter_init=0, feedback_init=0)
    
    match = True
    for i in range(100):
        if gen1.next_block() != gen2.next_block():
            match = False
            break
    
    print(f"100 blocks match: {match}")
    
    print("\n" + "=" * 50)
    print("PARC generator ready for use")