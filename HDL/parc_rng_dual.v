// parc_rng_dual.v - PARC RNG, dual-core (two PRINCE cores)
// Author: W.A. Susantha Wijesinghe
// Email: susantha@wyb.ac.lk
// Date: 15/10/2026
// SPDX-License-Identifier: MIT
// -----------------------------------------------------------------------------
// PARC RNG (dual-core) using PRINCE encryption cores
// Verilog-2005 (no SystemVerilog)
// -----------------------------------------------------------------------------
// Interface:
//   - Provide k0, k1 (64-bit each) for PRINCE
//   - Pulse start to generate one 64-bit output block
//   - Use load_seed to synchronously set initial counter and feedback
//   - 'valid' pulses high for 1 cycle with a fresh 64-bit 'out'
//   - 'busy' is high while cores are running
// -----------------------------------------------------------------------------

module parc_rng_dual
(
    input  wire         clk,
    input  wire         rst,          // synchronous, active-high

    // Control
    input  wire         start,        // 1-cycle pulse: request one output block
    input  wire         load_seed,    // 1-cycle pulse: sync load of seed values

    // Seeds
    input  wire [63:0]  seed_ctr,     // initial Ci (counter)
    input  wire [63:0]  seed_fb,      // initial Fi (feedback)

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
    // PRINCE dual cores: forward (f_i = Enc(K, Ci)) and reflected
    // (r_i = D_K(Ci), true PRINCE decryption via the alpha-reflection
    // relation). k0, k1 are passed unchanged to both cores; prince_enc's
    // 'reflect' port selects the pre-/post-whitening swap and k1^alpha core
    // key internally (see prince_enc.v) -- there is no k0^ALPHA construction
    // here anymore.
    // Plaintext 'p' for both is current counter value Ci
    // -------------------------------------------------------------------------
    wire [63:0] p_bus = ctr_r;

    // Forward core signals
    reg         fwd_start_r;
    wire [63:0] fwd_c;
    wire        fwd_busy;
    wire        fwd_done;

    // Reflected core signals
    reg         ref_start_r;
    wire [63:0] ref_c;
    wire        ref_busy;
    wire        ref_done;

    // Latches for results in case 'done' pulses do not align perfectly
    reg [63:0] fwd_c_latched;
    reg [63:0] ref_c_latched;
    reg        fwd_got_r;
    reg        ref_got_r;

    // Instantiate forward PRINCE core
    prince_enc u_prince_fwd (
        .clk     (clk),
        .rst     (rst),
        .start   (fwd_start_r),
        .reflect (1'b0),
        .p       (p_bus),
        .k0      (k0),
        .k1      (k1),
        .c       (fwd_c),
        .busy    (fwd_busy),
        .done    (fwd_done)
    );

    // Instantiate reflected PRINCE core
    prince_enc u_prince_ref (
        .clk     (clk),
        .rst     (rst),
        .start   (ref_start_r),
        .reflect (1'b1),
        .p       (p_bus),
        .k0      (k0),
        .k1      (k1),
        .c       (ref_c),
        .busy    (ref_busy),
        .done    (ref_done)
    );

    // -------------------------------------------------------------------------
    // Simple FSM for one-shot generation
    // IDLE -> LAUNCH -> WAIT -> OUTPUT -> IDLE
    // -------------------------------------------------------------------------
    localparam [1:0]
        S_IDLE   = 2'd0,
        S_LAUNCH = 2'd1,
        S_WAIT   = 2'd2,
        S_OUTPUT = 2'd3;

    reg [1:0] state, state_next;

    // 1-cycle strobes to cores
    reg launch_cores;

    // FSM next-state logic
    always @* begin
        state_next  = state;
        launch_cores = 1'b0;

        case (state)
            S_IDLE: begin
                if (start) begin
                    state_next  = S_LAUNCH;
                end
            end

            S_LAUNCH: begin
                // Fire 1-cycle start to both cores
                launch_cores = 1'b1;
                state_next   = S_WAIT;
            end

            S_WAIT: begin
                // Wait until both outputs are captured
                if (fwd_got_r && ref_got_r) begin
                    state_next = S_OUTPUT;
                end
            end

            S_OUTPUT: begin
                // Produce output + update state, then return to IDLE
                state_next = S_IDLE;
            end

            default: begin
                state_next = S_IDLE;
            end
        endcase
    end

    // -------------------------------------------------------------------------
    // Sequential logic
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (rst) begin
            // State
            state         <= S_IDLE;

            // Seeds
            ctr_r         <= 64'd0;
            fb_r          <= 64'd0;

            // Control
            fwd_start_r   <= 1'b0;
            ref_start_r   <= 1'b0;

            // Result latches/flags
            fwd_c_latched <= 64'd0;
            ref_c_latched <= 64'd0;
            fwd_got_r     <= 1'b0;
            ref_got_r     <= 1'b0;

            // Outputs
            out           <= 64'd0;
            valid         <= 1'b0;
            busy          <= 1'b0;
        end
        else begin
            // Default strobes low, valid low each cycle unless set
            fwd_start_r <= 1'b0;
            ref_start_r <= 1'b0;
            valid       <= 1'b0;

            // Seed load (synchronous)
            if (load_seed) begin
                ctr_r <= seed_ctr;
                fb_r  <= seed_fb;
            end

            // Advance FSM
            state <= state_next;

            case (state)
                S_IDLE: begin
                    busy      <= 1'b0;
                    // Clear any stale flags prior to a new operation
                    if (start) begin
                        fwd_got_r <= 1'b0;
                        ref_got_r <= 1'b0;
                    end
                end

                S_LAUNCH: begin
                    busy        <= 1'b1;
                    // 1-cycle start pulses to both cores
                    if (launch_cores) begin
                        fwd_start_r <= 1'b1;
                        ref_start_r <= 1'b1;
                    end
                    // ensure result flags are clear
                    fwd_got_r   <= 1'b0;
                    ref_got_r   <= 1'b0;
                end

                S_WAIT: begin
                    busy <= 1'b1;

                    // Latch results when done pulses arrive
                    if (fwd_done) begin
                        fwd_c_latched <= fwd_c;
                        fwd_got_r     <= 1'b1;
                    end
                    if (ref_done) begin
                        ref_c_latched <= ref_c;
                        ref_got_r     <= 1'b1;
                    end
                end

                S_OUTPUT: begin
                    // Compute Oi and update internal state:
                    // out = fi ^ Fi-1
                    // Fi = ri ^ out
                    // Ci+1 = Ci + 1
                    out   <= (fwd_c_latched ^ fb_r);
                    fb_r  <= (ref_c_latched ^ (fwd_c_latched ^ fb_r));
                    ctr_r <= ctr_r + 64'd1;

                    valid <= 1'b1;
                    busy  <= 1'b0;

                    // Clear flags to be ready for the next request
                    fwd_got_r <= 1'b0;
                    ref_got_r <= 1'b0;
                end

                default: begin
                    // no-op
                end
            endcase
        end
    end

endmodule
