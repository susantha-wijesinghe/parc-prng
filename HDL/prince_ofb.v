// prince_ofb.v - PRINCE-OFB baseline wrapper
// Author: W.A. Susantha Wijesinghe
// Email: susantha@wyb.ac.lk
// Date: 15/10/2026
// SPDX-License-Identifier: MIT
// -----------------------------------------------------------------------------
// PRINCE-OFB baseline (register + core) for the same-flow comparison.
// Verilog-2005 (no SystemVerilog). Reuses the prince_enc.v core
// (reflect tied to 0: plain forward PRINCE encryption).
//
// O_i = Enc(K, O_{i-1}), O_0 = F0 -- matches c/nist_stream_gen.c's "ofb" mode
// and python/parc_generator.py's model exactly (same key/register convention).
//
// Handshake: identical to parc_rng_single/parc_rng_dual/prince_ctr
// (start/valid/busy, synchronous active-high reset, synchronous load_seed).
// Only 'seed_fb' is meaningful here (it seeds the feedback register with
// F0); 'seed_ctr' is accepted but unused, kept only for interface parity
// with the other three designs in the Vivado flow scripts.
// -----------------------------------------------------------------------------
module prince_ofb
(
    input  wire         clk,
    input  wire         rst,          // synchronous, active-high

    input  wire         start,        // 1-cycle pulse: request one output block
    input  wire         load_seed,    // 1-cycle pulse: sync load of seed values

    input  wire [63:0]  seed_ctr,     // unused (interface parity only)
    input  wire [63:0]  seed_fb,      // initial register value F0

    input  wire [63:0]  k0,
    input  wire [63:0]  k1,

    output reg  [63:0]  out,          // Oi = Enc(K, O_{i-1})
    output reg          valid,        // 1-cycle pulse when 'out' is valid
    output reg          busy          // high while computing this block
);

    reg [63:0] fb_r;   // O_{i-1}, updated to O_i after each block

    reg         core_start_r;
    wire [63:0] core_c;
    wire        core_busy;
    wire        core_done;

    wire [63:0] p_bus = fb_r;

    prince_enc u_prince (
        .clk     (clk),
        .rst     (rst),
        .start   (core_start_r),
        .reflect (1'b0),          // plain forward encryption, no reflection
        .p       (p_bus),
        .k0      (k0),
        .k1      (k1),
        .c       (core_c),
        .busy    (core_busy),
        .done    (core_done)
    );

    localparam [1:0]
        S_IDLE   = 2'd0,
        S_LAUNCH = 2'd1,
        S_WAIT   = 2'd2,
        S_OUTPUT = 2'd3;

    reg [1:0] state, state_next;
    reg       launch_core;

    always @* begin
        state_next  = state;
        launch_core = 1'b0;

        case (state)
            S_IDLE:   if (start) state_next = S_LAUNCH;
            S_LAUNCH: begin
                launch_core = 1'b1;
                state_next  = S_WAIT;
            end
            S_WAIT:   if (core_done) state_next = S_OUTPUT;
            S_OUTPUT: state_next = S_IDLE;
            default:  state_next = S_IDLE;
        endcase
    end

    reg [63:0] c_latched;

    always @(posedge clk) begin
        if (rst) begin
            state        <= S_IDLE;
            fb_r         <= 64'd0;
            core_start_r <= 1'b0;
            c_latched    <= 64'd0;
            out          <= 64'd0;
            valid        <= 1'b0;
            busy         <= 1'b0;
        end else begin
            core_start_r <= 1'b0;
            valid        <= 1'b0;

            if (load_seed) fb_r <= seed_fb;

            state <= state_next;

            case (state)
                S_IDLE: busy <= 1'b0;

                S_LAUNCH: begin
                    busy <= 1'b1;
                    if (launch_core) core_start_r <= 1'b1;
                end

                S_WAIT: begin
                    busy <= 1'b1;
                    if (core_done) c_latched <= core_c;
                end

                S_OUTPUT: begin
                    out   <= c_latched;
                    fb_r  <= c_latched;   // O_i becomes next round's O_{i-1}
                    valid <= 1'b1;
                    busy  <= 1'b0;
                end

                default: ;
            endcase
        end
    end

endmodule
