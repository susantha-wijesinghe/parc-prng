// prince_ctr.v - PRINCE-CTR baseline wrapper
// Author: W.A. Susantha Wijesinghe
// Email: susantha@wyb.ac.lk
// Date: 15/10/2026
// SPDX-License-Identifier: MIT
// -----------------------------------------------------------------------------
// PRINCE-CTR baseline (counter + core) for the same-flow comparison.
// Verilog-2005 (no SystemVerilog). Reuses the prince_enc.v core
// (reflect tied to 0: plain forward PRINCE encryption).
//
// O_i = Enc(K, C_i), C_i = C0 + i  -- matches c/nist_stream_gen.c's "ctr" mode
// and python/parc_generator.py's model exactly (same key/counter convention).
//
// Handshake: identical to parc_rng_single/parc_rng_dual (start/valid/busy,
// synchronous active-high reset, synchronous load_seed) so the same style of
// testbench/latency harness applies. Only 'seed_ctr' is meaningful here;
// 'seed_fb' is accepted but unused, kept only so all four designs (PARC
// single/dual, CTR, OFB) share one port list for the Vivado flow scripts.
// -----------------------------------------------------------------------------
module prince_ctr
(
    input  wire         clk,
    input  wire         rst,          // synchronous, active-high

    input  wire         start,        // 1-cycle pulse: request one output block
    input  wire         load_seed,    // 1-cycle pulse: sync load of seed values

    input  wire [63:0]  seed_ctr,     // initial counter C0
    input  wire [63:0]  seed_fb,      // unused (interface parity only)

    input  wire [63:0]  k0,
    input  wire [63:0]  k1,

    output reg  [63:0]  out,          // Oi = Enc(K, Ci)
    output reg          valid,        // 1-cycle pulse when 'out' is valid
    output reg          busy          // high while computing this block
);

    reg [63:0] ctr_r;   // Ci

    reg         core_start_r;
    wire [63:0] core_c;
    wire        core_busy;
    wire        core_done;

    wire [63:0] p_bus = ctr_r;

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
            ctr_r        <= 64'd0;
            core_start_r <= 1'b0;
            c_latched    <= 64'd0;
            out          <= 64'd0;
            valid        <= 1'b0;
            busy         <= 1'b0;
        end else begin
            core_start_r <= 1'b0;
            valid        <= 1'b0;

            if (load_seed) ctr_r <= seed_ctr;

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
                    ctr_r <= ctr_r + 64'd1;
                    valid <= 1'b1;
                    busy  <= 1'b0;
                end

                default: ;
            endcase
        end
    end

endmodule
