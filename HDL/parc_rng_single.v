// parc_rng_single.v - PARC RNG, single-core (time-multiplexed PRINCE core)
// Author: W.A. Susantha Wijesinghe
// Email: susantha@wyb.ac.lk
// Date: 15/10/2026
// SPDX-License-Identifier: MIT
// -----------------------------------------------------------------------------
// PARC RNG (single-core, time-multiplexed) using one PRINCE encryption core
// Verilog-2005 (no SystemVerilog)
//
// Sequence per output block:
//   1) Launch PRINCE forward on plaintext Ci (reflect=0) -> fi = Enc(K, Ci)
//   2) Launch PRINCE reflected on plaintext Ci (reflect=1) -> ri = D_K(Ci)
//      (alpha-reflection: pre/post-whitening swapped, core key k1^alpha --
//      see prince_enc.v)
//   3) out = fi ^ F_{i-1};  F_i = ri ^ out;  Ci <- Ci+1
//
// Handshake:
//   - Pulse 'start' for one cycle to request one 64-bit output block
//   - 'valid' pulses for one cycle when 'out' is ready
//   - 'busy' stays high during the two sequential encryptions
//
// Notes:
//   - Synchronous active-high reset
//   - Synchronous seeding via 'load_seed'
//   - Do not assert load_seed while busy=1
// -----------------------------------------------------------------------------
module parc_rng_single
(
    input  wire         clk,
    input  wire         rst,          // synchronous, active-high

    // Control
    input  wire         start,        // 1-cycle pulse: request one output block
    input  wire         load_seed,    // 1-cycle pulse: sync load of seed values

    // Seeds
    input  wire [63:0]  seed_ctr,     // initial counter Ci
    input  wire [63:0]  seed_fb,      // initial feedback F_{-1}

    // PRINCE keys
    input  wire [63:0]  k0,
    input  wire [63:0]  k1,

    // Output block
    output reg  [63:0]  out,          // Oi
    output reg          valid,        // 1-cycle pulse when 'out' is valid
    output reg          busy          // high while computing this block
);

    // -------------------------------------------------------------------------
    // Internal state: counter Ci and feedback Fi
    // -------------------------------------------------------------------------
    reg [63:0] ctr_r;   // Ci
    reg [63:0] fb_r;    // Fi-1 / Fi

    // -------------------------------------------------------------------------
    // Single PRINCE core instance, time-multiplexed between the forward and
    // reflected (alpha-reflection) directions via prince_enc's 'reflect' port.
    // prince_enc internally swaps pre-/post-whitening keys and XORs alpha
    // into the core key when reflect=1, so r_i = D_K(Ci) (true PRINCE
    // decryption) -- k0, k1 are passed unchanged in both cases.
    // -------------------------------------------------------------------------
    reg         core_start_r;
    wire [63:0] core_c;
    wire        core_busy;
    wire        core_done;

    // 0: forward direction (f_i = Enc(K, Ci)), 1: reflected direction (r_i = D_K(Ci))
    reg         use_reflected_r;

    // Plaintext is always current counter Ci
    wire [63:0] p_bus = ctr_r;

    prince_enc u_prince (
        .clk     (clk),
        .rst     (rst),
        .start   (core_start_r),
        .reflect (use_reflected_r),
        .p       (p_bus),
        .k0      (k0),
        .k1      (k1),
        .c       (core_c),
        .busy    (core_busy),
        .done    (core_done)
    );

    // Latches for fi and ri
    reg [63:0] fi_latched;
    reg [63:0] ri_latched;

    // -------------------------------------------------------------------------
    // FSM
    //   IDLE -> LAUNCH_F -> WAIT_F -> LAUNCH_R -> WAIT_R -> OUTPUT -> IDLE
    // -------------------------------------------------------------------------
    localparam [2:0]
        S_IDLE    = 3'd0,
        S_LAUNCHF = 3'd1,
        S_WAITF   = 3'd2,
        S_LAUNCHR = 3'd3,
        S_WAITR   = 3'd4,
        S_OUTPUT  = 3'd5;

    reg [2:0] state, state_next;

    reg launch_core; // combinational strobe

    // Next-state logic
    always @* begin
        state_next  = state;
        launch_core = 1'b0;

        case (state)
            S_IDLE: begin
                if (start) state_next = S_LAUNCHF;
            end

            S_LAUNCHF: begin
                launch_core = 1'b1;           // start forward K
                state_next  = S_WAITF;
            end

            S_WAITF: begin
                if (core_done) state_next = S_LAUNCHR;
            end

            S_LAUNCHR: begin
                launch_core = 1'b1;           // start reflected K'
                state_next  = S_WAITR;
            end

            S_WAITR: begin
                if (core_done) state_next = S_OUTPUT;
            end

            S_OUTPUT: begin
                state_next = S_IDLE;
            end

            default: state_next = S_IDLE;
        endcase
    end

    // Sequential logic
    always @(posedge clk) begin
        if (rst) begin
            state           <= S_IDLE;
            ctr_r           <= 64'd0;
            fb_r            <= 64'd0;

            core_start_r    <= 1'b0;
            use_reflected_r <= 1'b0;

            fi_latched      <= 64'd0;
            ri_latched      <= 64'd0;

            out             <= 64'd0;
            valid           <= 1'b0;
            busy            <= 1'b0;
        end else begin
            // Defaults
            core_start_r <= 1'b0;
            valid        <= 1'b0;

            // Seed load (synchronous). Avoid asserting while busy=1.
            if (load_seed) begin
                ctr_r <= seed_ctr;
                fb_r  <= seed_fb;
            end

            // Advance FSM
            state <= state_next;

            case (state)
                S_IDLE: begin
                    busy            <= 1'b0;
                    use_reflected_r <= 1'b0; // next launch uses forward key
                end

                S_LAUNCHF: begin
                    busy            <= 1'b1;
                    use_reflected_r <= 1'b0; // forward (K)
                    if (launch_core) core_start_r <= 1'b1;
                end

                S_WAITF: begin
                    busy <= 1'b1;
                    if (core_done) begin
                        fi_latched <= core_c;   // capture f_i
                    end
                end

                S_LAUNCHR: begin
                    busy            <= 1'b1;
                    use_reflected_r <= 1'b1; // reflected (K')
                    if (launch_core) core_start_r <= 1'b1;
                end

                S_WAITR: begin
                    busy <= 1'b1;
                    if (core_done) begin
                        ri_latched <= core_c;   // capture r_i
                    end
                end

                S_OUTPUT: begin
                    // out = fi ^ F_{i-1}
                    out   <= (fi_latched ^ fb_r);
                    // F_i = r_i ^ out
                    fb_r  <= (ri_latched ^ (fi_latched ^ fb_r));
                    // Ci <- Ci + 1
                    ctr_r <= ctr_r + 64'd1;

                    valid <= 1'b1;
                    busy  <= 1'b0;
                end

                default: begin
                    // no-op
                end
            endcase
        end
    end

endmodule
