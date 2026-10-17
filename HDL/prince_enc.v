// prince_enc.v - PRINCE encryption core with alpha-reflection input
// Author: W.A. Susantha Wijesinghe
// Email: susantha@wyb.ac.lk
// Date: 15/10/2026
// SPDX-License-Identifier: MIT
// PRINCE encryption core (FSM-based, Verilog-2005, synthesizable)
// One block per start pulse; ~16 cycles latency.
// Clean done/busy generation (registered), no SV features.

`timescale 1ns/1ps

module prince_enc (
    input  wire         clk,
    input  wire         rst,       // synchronous, active-high
    input  wire         start,     // pulse to start encryption
    input  wire         reflect,   // 0: PRINCE_{k0||k0'||k1}(p) (forward)
                                    // 1: PRINCE_{k0'||k0||(k1^alpha)}(p), i.e.
                                    //    PRINCE^-1_{k0||k0'||k1}(p) -- Borghoff
                                    //    et al.'s alpha-reflection relation.
                                    //    Sampled only on the 'start' cycle.
    input  wire [63:0]  p,         // plaintext
    input  wire [63:0]  k0,        // K0
    input  wire [63:0]  k1,        // K1
    output reg  [63:0]  c,         // ciphertext (valid when done=1)
    output reg          busy,      // high while computing
    output reg          done       // 1-cycle pulse when 'c' valid
);

    // ----------------------------------------------------------------
    // FSM states
    // ----------------------------------------------------------------
    localparam S_IDLE   = 4'd0;
    localparam S_R1     = 4'd2;   // rounds 1..5: x = M(S(x)) ^ k1 ^ RC[r]
    localparam S_MID_A  = 4'd3;   // x = S(x)
    localparam S_MID_B  = 4'd4;   // x = M'(x)
    localparam S_MID_C  = 4'd5;   // x = S^-1(x)
    localparam S_R2     = 4'd6;   // rounds 6..10: x = S^-1(M^-1(x ^ k1 ^ RC[r]))
    localparam S_FINAL  = 4'd7;   // x = x ^ k1 ^ RC11
    localparam S_DONE   = 4'd8;   // pulse done, compute c = x ^ k0'

    reg [3:0]  st, st_n;
    reg [3:0]  rctr, rctr_n;      // round counter
    reg [63:0] x, x_n;            // state
    reg [63:0] k0r, k0r_n;        // k0'
    reg [63:0] k0_hold, k1_hold;  // latched keys
    reg [63:0] p_hold;

    // ----------------------------------------------------------------
    // Next-state / datapath comb
    // ----------------------------------------------------------------
    wire [63:0] rc0  = rc_const(4'd0);
    wire [63:0] rc11 = rc_const(4'd11);   // also serves as PRINCE's alpha constant

    // k0' = ROTR1(k0) ^ {63'b0, k0[63]} (Borghoff et al.) -- the single
    // place this is computed; both the forward and reflected directions
    // below reuse this same wire, never re-deriving it.
    wire [63:0] k0_prime = {k0[0], k0[63:1]} ^ {63'd0, k0[63]};

    always @* begin
        // defaults
        st_n   = st;
        rctr_n = rctr;
        x_n    = x;
        k0r_n  = k0r;

        case (st)
        S_IDLE: begin
            if (start) begin
                if (reflect) begin
                    // PRINCE_{k0'||k0||(k1^alpha)}(p) == PRINCE^-1_{k0||k0'||k1}(p):
                    // pre-whitening k0', post-whitening k0, core key k1^alpha.
                    k0r_n = k0;
                    x_n   = (p ^ k0_prime) ^ ((k1 ^ rc11) ^ rc0);
                end else begin
                    // PRINCE_{k0||k0'||k1}(p): pre-whitening k0, post-whitening
                    // k0', core key k1.
                    k0r_n = k0_prime;
                    x_n   = (p ^ k0) ^ (k1 ^ rc0);
                end
                rctr_n= 4'd1;
                st_n  = S_R1;
            end
        end

        // Rounds 1..5: x = M(S(x)) ^ k1 ^ RC[r]
        S_R1: begin
            x_n = m_layer( sbox_layer(x) ) ^ (k1_hold ^ rc_const(rctr));
            if (rctr == 4'd5) st_n = S_MID_A;
            else              rctr_n = rctr + 4'd1;
        end

        // Middle layer S -> M' -> S^-1
        S_MID_A: begin x_n = sbox_layer(x);     st_n = S_MID_B; end
        S_MID_B: begin x_n = m_prime_layer(x);  st_n = S_MID_C; end
        S_MID_C: begin x_n = sbox_inv_layer(x); rctr_n = 4'd6; st_n = S_R2; end

        // Rounds 6..10: x = S^-1(M^-1(x ^ k1 ^ RC[r]))
        S_R2: begin
            x_n = sbox_inv_layer( m_inv_layer( x ^ (k1_hold ^ rc_const(rctr)) ) );
            if (rctr == 4'd10) st_n = S_FINAL;
            else               rctr_n = rctr + 4'd1;
        end

        // Final whitening before output
        S_FINAL: begin
            x_n = x ^ (k1_hold ^ rc11);
            st_n = S_DONE;
        end

        // Pulse done and go idle
        S_DONE: begin
            st_n = S_IDLE;
        end

        default: st_n = S_IDLE;
        endcase
    end

    // ----------------------------------------------------------------
    // Sequential regs / outputs
    // ----------------------------------------------------------------
    always @(posedge clk) begin
        if (rst) begin
            st      <= S_IDLE;
            rctr    <= 4'd0;
            x       <= 64'd0;
            k0r     <= 64'd0;
            k0_hold <= 64'd0;
            k1_hold <= 64'd0;
            p_hold  <= 64'd0;
            c       <= 64'd0;
            busy    <= 1'b0;
            done    <= 1'b0;
        end else begin
            st   <= st_n;
            rctr <= rctr_n;
            x    <= x_n;
            k0r  <= k0r_n;

            // latch inputs at the *start* of a job. The core key is baked in
            // here as k1^alpha when reflect=1, so every later use of
            // k1_hold (S_R1/S_R2/S_FINAL) needs no further change.
            if (st == S_IDLE && start) begin
                k0_hold <= k0;
                k1_hold <= reflect ? (k1 ^ rc11) : k1;
                p_hold  <= p;
            end

            // compute ciphertext and pulse done in S_DONE
            if (st == S_FINAL) begin
                c <= x_n ^ k0r;  // x_n already = x ^ (k1 ^ RC11)
            end

            done <= (st == S_DONE);          // 1-cycle pulse when in S_DONE
            busy <= (st != S_IDLE);          // busy whenever not idle
        end
    end

    // ----------------------------------------------------------------
    // Helpers (combinational)
    // ----------------------------------------------------------------

    // Round constants RC[0..11]
    function [63:0] rc_const;
        input [3:0] idx;
        begin
            case (idx)
            4'd0:  rc_const = 64'h0000000000000000;
            4'd1:  rc_const = 64'h13198a2e03707344;
            4'd2:  rc_const = 64'ha4093822299f31d0;
            4'd3:  rc_const = 64'h082efa98ec4e6c89;
            4'd4:  rc_const = 64'h452821e638d01377;
            4'd5:  rc_const = 64'hbe5466cf34e90c6c;
            4'd6:  rc_const = 64'h7ef84f78fd955cb1;
            4'd7:  rc_const = 64'h85840851f1ac43aa;
            4'd8:  rc_const = 64'hc882d32f25323c54;
            4'd9:  rc_const = 64'h64a51195e0e3610d;
            4'd10: rc_const = 64'hd3b5a399ca0c2399;
            4'd11: rc_const = 64'hc0ac29b7c97c50dd; // ALPHA
            default: rc_const = 64'h0;
            endcase
        end
    endfunction

    // S-box
    function [63:0] sbox_layer;
        input [63:0] in64;
        reg   [63:0] out64;
        reg   [3:0]  v, w;
        integer i;
        begin
            out64 = 64'd0;
            for (i = 0; i < 16; i = i + 1) begin
                v = (in64 >> (i*4)) & 4'hF;
                case (v)
                    4'h0: w = 4'hB; 4'h1: w = 4'hF; 4'h2: w = 4'h3; 4'h3: w = 4'h2;
                    4'h4: w = 4'hA; 4'h5: w = 4'hC; 4'h6: w = 4'h9; 4'h7: w = 4'h1;
                    4'h8: w = 4'h6; 4'h9: w = 4'h7; 4'hA: w = 4'h8; 4'hB: w = 4'h0;
                    4'hC: w = 4'hE; 4'hD: w = 4'h5; 4'hE: w = 4'hD; 4'hF: w = 4'h4;
                endcase
                out64 = out64 | ( ( {60'd0, w} ) << (i*4) );
            end
            sbox_layer = out64;
        end
    endfunction

    // Inverse S-box
    function [63:0] sbox_inv_layer;
        input [63:0] in64;
        reg   [63:0] out64;
        reg   [3:0]  v, w;
        integer i;
        begin
            out64 = 64'd0;
            for (i = 0; i < 16; i = i + 1) begin
                v = (in64 >> (i*4)) & 4'hF;
                case (v)
                    4'h0: w = 4'hB; 4'h1: w = 4'h7; 4'h2: w = 4'h3; 4'h3: w = 4'h2;
                    4'h4: w = 4'hF; 4'h5: w = 4'hD; 4'h6: w = 4'h8; 4'h7: w = 4'h9;
                    4'h8: w = 4'hA; 4'h9: w = 4'h6; 4'hA: w = 4'h4; 4'hB: w = 4'h0;
                    4'hC: w = 4'h5; 4'hD: w = 4'hE; 4'hE: w = 4'hC; 4'hF: w = 4'h1;
                endcase
                out64 = out64 | ( ( {60'd0, w} ) << (i*4) );
            end
            sbox_inv_layer = out64;
        end
    endfunction

    // ShiftRows on 4x4 nibbles (row r rotates by r nibbles left; inverse rotates right)
    function [63:0] shift_rows;
        input [63:0] in64;
        input        inv;   // 0: forward, 1: inverse
        reg   [63:0] out64;
        reg   [63:0] row, mask;
        integer r;
        integer sh; // shift in bits
        begin
            out64 = 64'd0;
            for (r = 0; r < 4; r = r + 1) begin
                mask = (64'hF000F000F000F000 >> (4*r));
                row  = in64 & mask;
                sh   = r*16;
                if (r == 0) begin
                    out64 = out64 | row; // row0 unchanged
                end else if (inv) begin
                    out64 = out64 | ((row >> sh) | (row << (64 - sh)));
                end else begin
                    out64 = out64 | ((row << sh) | (row >> (64 - sh)));
                end
            end
            shift_rows = out64;
        end
    endfunction

    // 16x16 GF(2) matrix multiply
    function [15:0] gf2_mat_mult16_1;
        input [15:0] in16;
        input [255:0] flat; // 16 rows * 16 bits, row0 at [15:0], row15 at [255:240]
        reg   [15:0] acc;
        reg   [15:0] row;
        integer i;
        begin
            acc = 16'd0;
            for (i = 0; i < 16; i = i + 1) begin
                row = flat[(i*16)+15 -: 16]; // Icarus accepts this; synth tools too
                if (in16[i]) acc = acc ^ row;
            end
            gf2_mat_mult16_1 = acc;
        end
    endfunction

    // M' layer (as per spec)
    function [63:0] m_prime_layer;
        input [63:0] in64;
        reg [15:0] c0, c1, c2, c3;
        reg [255:0] M0;
        reg [255:0] M1;
        begin
            M0 = {
                16'h0888,16'h4044,16'h2202,16'h1110,
                16'h8880,16'h0444,16'h2022,16'h1101,
                16'h8808,16'h4440,16'h0222,16'h1011,
                16'h8088,16'h4404,16'h2220,16'h0111
            };
            M1 = {
                16'h8880,16'h0444,16'h2022,16'h1101,
                16'h8808,16'h4440,16'h0222,16'h1011,
                16'h8088,16'h4404,16'h2220,16'h0111,
                16'h0888,16'h4044,16'h2202,16'h1110
            };
            c0 = gf2_mat_mult16_1(in64[15:0],   M0);
            c1 = gf2_mat_mult16_1(in64[31:16],  M1);
            c2 = gf2_mat_mult16_1(in64[47:32],  M1);
            c3 = gf2_mat_mult16_1(in64[63:48],  M0);
            m_prime_layer = {c3, c2, c1, c0};
        end
    endfunction

    function [63:0] m_layer;
        input [63:0] in64;
        begin
            m_layer = shift_rows(m_prime_layer(in64), 1'b0);
        end
    endfunction

    function [63:0] m_inv_layer;
        input [63:0] in64;
        begin
            m_inv_layer = m_prime_layer(shift_rows(in64, 1'b1));
        end
    endfunction

endmodule
