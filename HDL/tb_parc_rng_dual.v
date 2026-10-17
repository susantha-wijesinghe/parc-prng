// tb_parc_rng_dual.v - self-checking testbench, PARC dual-core
// Author: W.A. Susantha Wijesinghe
// Email: susantha@wyb.ac.lk
// Date: 15/10/2026
// SPDX-License-Identifier: MIT

`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// Testbench for PARC RNG (dual-core) using PRINCE cores
// - Pure Verilog-2005
// - Self-checking against a predictor that also uses prince_enc
// -----------------------------------------------------------------------------
module tb_parc_rng_dual;

    // Clock & reset
    reg clk;
    reg rst;

    // DUT control
    reg         tb_start;
    reg         tb_load_seed;
    reg [63:0]  tb_seed_ctr;
    reg [63:0]  tb_seed_fb;
    reg [63:0]  tb_k0;
    reg [63:0]  tb_k1;

    wire [63:0] dut_out;
    wire        dut_valid;
    wire        dut_busy;

    // Predictor (reference model) signals
    reg         pred_launch;        // one-shot to start predictor cores
    reg [63:0]  pred_ctr;           // counter (Ci)
    reg [63:0]  pred_fb;            // feedback (Fi-1)
    reg [63:0]  pred_last_O;        // last computed Oi for scoreboard
    reg         pred_ready;         // goes high for 1 cycle when pred_last_O updated

    // Forward predictor PRINCE
    reg         pred_fwd_start;
    wire [63:0] pred_fwd_c;
    wire        pred_fwd_busy;
    wire        pred_fwd_done;

    // Reflected predictor PRINCE
    reg         pred_ref_start;
    wire [63:0] pred_ref_c;
    wire        pred_ref_busy;
    wire        pred_ref_done;

    // Latches + got flags for predictor results
    reg [63:0] pred_fwd_c_latched;
    reg [63:0] pred_ref_c_latched;
    reg        pred_fwd_got;
    reg        pred_ref_got;

    // Test bookkeeping
    integer i;
    integer NUM_BLOCKS;
    integer pass_cnt, fail_cnt;

    // -------------------------------------------------------------------------
    // Clock generation: 100 MHz (10 ns period)
    // -------------------------------------------------------------------------
    initial begin
        clk = 1'b0;
        forever #5 clk = ~clk;
    end

    // -------------------------------------------------------------------------
    // DUT: PARC RNG dual-core
    // -------------------------------------------------------------------------
    parc_rng_dual dut (
        .clk       (clk),
        .rst       (rst),
        .start     (tb_start),
        .load_seed (tb_load_seed),
        .seed_ctr  (tb_seed_ctr),
        .seed_fb   (tb_seed_fb),
        .k0        (tb_k0),
        .k1        (tb_k1),
        .out       (dut_out),
        .valid     (dut_valid),
        .busy      (dut_busy)
    );

    // -------------------------------------------------------------------------
    // Predictor cores (use the same prince_enc RTL as DUT)
    // -------------------------------------------------------------------------
    prince_enc u_pred_fwd (
        .clk     (clk),
        .rst     (rst),
        .start   (pred_fwd_start),
        .reflect (1'b0),
        .p       (pred_ctr),
        .k0      (tb_k0),
        .k1      (tb_k1),
        .c       (pred_fwd_c),
        .busy    (pred_fwd_busy),
        .done    (pred_fwd_done)
    );

    // r_i = D_K(Ci) via prince_enc's alpha-reflection ('reflect' port),
    // as in the DUT (parc_rng_dual.v).
    prince_enc u_pred_ref (
        .clk     (clk),
        .rst     (rst),
        .start   (pred_ref_start),
        .reflect (1'b1),
        .p       (pred_ctr),
        .k0      (tb_k0),
        .k1      (tb_k1),
        .c       (pred_ref_c),
        .busy    (pred_ref_busy),
        .done    (pred_ref_done)
    );

    // -------------------------------------------------------------------------
    // Stimulus + control
    // -------------------------------------------------------------------------
    initial begin
        // Defaults
        rst          = 1'b1;
        tb_start     = 1'b0;
        tb_load_seed = 1'b0;

        tb_seed_ctr  = 64'h0000_0000_0000_0000;
        tb_seed_fb   = 64'h0000_0000_0000_0000;

        // Example keys (you can swap these for your evaluated key sets)
        tb_k0        = 64'h0000_0000_0000_0000;
        tb_k1        = 64'h0000_0000_0000_0000;

        pred_launch  = 1'b0;
        pred_fwd_start = 1'b0;
        pred_ref_start = 1'b0;
        pred_ctr     = 64'd0;
        pred_fb      = 64'd0;
        pred_last_O  = 64'd0;
        pred_ready   = 1'b0;
        pred_fwd_c_latched = 64'd0;
        pred_ref_c_latched = 64'd0;
        pred_fwd_got = 1'b0;
        pred_ref_got = 1'b0;

        pass_cnt = 0;
        fail_cnt = 0;

        // How many blocks to test (can override with +N=###)
        NUM_BLOCKS = 20;
        if ($value$plusargs("N=%d", NUM_BLOCKS)) begin
            $display("Using NUM_BLOCKS from plusargs: %0d", NUM_BLOCKS);
        end

        // Reset sequence. Use nonblocking assignment for signals set right
        // after @(posedge clk) -- a blocking assignment there races the
        // DUT's own always @(posedge clk) sampling of the same edge.
        repeat (5) @(posedge clk);
        rst <= 1'b0;
        @(posedge clk);

        // Load seeds synchronously
        tb_load_seed <= 1'b1;
        @(posedge clk);
        tb_load_seed <= 1'b0;

        // Sync predictor state to same seeds
        pred_ctr <= tb_seed_ctr;
        pred_fb  <= tb_seed_fb;

        // Small settle
        repeat (2) @(posedge clk);

        // Main test loop
        for (i = 0; i < NUM_BLOCKS; i = i + 1) begin
            // Launch both DUT and predictor in the same cycle
            tb_start      <= 1'b1;
            pred_launch   <= 1'b1;
            @(posedge clk);
            tb_start      <= 1'b0;
            pred_launch   <= 1'b0;

            // Wait for predictor to produce expected 'O'
            wait_pred_block();

            // Wait for DUT valid for this block, then compare
            wait (dut_valid === 1'b1);
            compare_block(dut_out, pred_last_O, i);

            // Small separation (optional)
            @(posedge clk);
        end

        // Summary
        $display("============================================================");
        $display("PARC RNG TB SUMMARY: PASS=%0d  FAIL=%0d  (Total=%0d)", pass_cnt, fail_cnt, NUM_BLOCKS);
        $display("============================================================");

        if (fail_cnt == 0) begin
            $display("TB RESULT: PASS");
        end else begin
            $display("TB RESULT: FAIL");
        end

        $finish;
    end

    // -------------------------------------------------------------------------
    // Predictor launch and result collection
    // - Launch both predictor cores together when pred_launch pulses
    // - Latch each result on its 'done'
    // - When both done: O = fwd ^ FB; FB = ref ^ O; CTR++ ; pred_ready=1
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (rst) begin
            pred_fwd_start   <= 1'b0;
            pred_ref_start   <= 1'b0;
            pred_fwd_c_latched <= 64'd0;
            pred_ref_c_latched <= 64'd0;
            pred_fwd_got     <= 1'b0;
            pred_ref_got     <= 1'b0;
            pred_last_O      <= 64'd0;
            pred_ready       <= 1'b0;
        end else begin
            // one-shots default low
            pred_fwd_start <= 1'b0;
            pred_ref_start <= 1'b0;
            pred_ready     <= 1'b0;

            // Launch on pulse
            if (pred_launch) begin
                pred_fwd_start <= 1'b1;
                pred_ref_start <= 1'b1;
                // clear got flags for new block
                pred_fwd_got   <= 1'b0;
                pred_ref_got   <= 1'b0;
            end

            // Capture results
            if (pred_fwd_done) begin
                pred_fwd_c_latched <= pred_fwd_c;
                pred_fwd_got       <= 1'b1;
            end
            if (pred_ref_done) begin
                pred_ref_c_latched <= pred_ref_c;
                pred_ref_got       <= 1'b1;
            end

            // When both results available, form O and update state
            if (pred_fwd_got && pred_ref_got) begin
                pred_last_O <= (pred_fwd_c_latched ^ pred_fb);                        // Oi
                pred_fb     <= (pred_ref_c_latched ^ (pred_fwd_c_latched ^ pred_fb)); // Fi
                pred_ctr    <= pred_ctr + 64'd1;                                      // Ci+1
                pred_ready  <= 1'b1; // one-cycle pulse
                // clear flags for next request
                pred_fwd_got <= 1'b0;
                pred_ref_got <= 1'b0;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Tasks
    // -------------------------------------------------------------------------
    task wait_pred_block;
        begin
            // Wait until predictor indicates expected O is ready
            wait (pred_ready === 1'b1);
            @(posedge clk);
        end
    endtask

    task compare_block;
        input [63:0] got;
        input [63:0] exp;
        input integer idx;
        begin
            if (got === exp) begin
                pass_cnt = pass_cnt + 1;
                $display("PASS[%0d]: OUT=%016h  (expected %016h)", idx, got, exp);
            end else begin
                fail_cnt = fail_cnt + 1;
                $display("FAIL[%0d]: OUT=%016h  (expected %016h)", idx, got, exp);
            end
        end
    endtask

endmodule
