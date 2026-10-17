// tb_parc_rng_single.v - self-checking testbench, PARC single-core
// Author: W.A. Susantha Wijesinghe
// Email: susantha@wyb.ac.lk
// Date: 15/10/2026
// SPDX-License-Identifier: MIT

`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// Testbench: PARC RNG (single-core, time-multiplexed) self-checking
// - Pure Verilog-2005
// - Predictor uses two PRINCE cores (forward K, reflected K')
// - Compares DUT output vs predictor O_i per block
// -----------------------------------------------------------------------------
module tb_parc_rng_single;

    // Clock & reset
    reg clk;
    reg rst;

    // DUT interface
    reg         tb_start;
    reg         tb_load_seed;
    reg [63:0]  tb_seed_ctr;
    reg [63:0]  tb_seed_fb;
    reg [63:0]  tb_k0;
    reg [63:0]  tb_k1;

    wire [63:0] dut_out;
    wire        dut_valid;
    wire        dut_busy;

    // Predictor signals
    reg         pred_launch;
    reg [63:0]  pred_ctr;         // Ci
    reg [63:0]  pred_fb;          // F_{i-1}
    reg [63:0]  pred_last_O;      // Oi
    reg         pred_ready;       // pulse when pred_last_O updated

    // Predictor PRINCE cores
    reg         pred_fwd_start;
    wire [63:0] pred_fwd_c;
    wire        pred_fwd_busy;
    wire        pred_fwd_done;

    reg         pred_ref_start;
    wire [63:0] pred_ref_c;
    wire        pred_ref_busy;
    wire        pred_ref_done;

    // Predictor result latches/flags
    reg [63:0] pred_fwd_c_latched;
    reg [63:0] pred_ref_c_latched;
    reg        pred_fwd_got;
    reg        pred_ref_got;

    // Bookkeeping
    integer i;
    integer NUM_BLOCKS;
    integer pass_cnt, fail_cnt;

    // Optional file logging
    integer fd;
    integer enable_log;

    // Optional VCD
    integer enable_vcd;

    // Simple cycle counter for rough latency check (optional)
    integer cyc_count;
    integer cyc_at_start;
    integer cyc_at_valid;
    integer acc_latency;
    integer lat_samples;

    // -------------------------------------------------------------------------
    // Clock: 100 MHz (10 ns period)
    // -------------------------------------------------------------------------
    initial begin
        clk = 1'b0;
        forever #5 clk = ~clk;
    end

    // Global cycle counter
    always @(posedge clk) begin
        cyc_count <= cyc_count + 1;
        if (rst) cyc_count <= 0;
    end

    // -------------------------------------------------------------------------
    // DUT: single-core PARC RNG
    // -------------------------------------------------------------------------
    parc_rng_single dut (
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
    // Predictor PRINCE cores (same RTL as DUT's PRINCE)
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
    // as in the DUT (parc_rng_single.v).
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
    // Stimulus & self-check
    // -------------------------------------------------------------------------
    initial begin
        // Defaults
        rst            = 1'b1;
        tb_start       = 1'b0;
        tb_load_seed   = 1'b0;

        // Default seeds/keys (override via plusargs)
        tb_seed_ctr    = 64'h0000_0000_0000_0000;
        tb_seed_fb     = 64'h0000_0000_0000_0000;
        tb_k0          = 64'h0000_0000_0000_0000;
        tb_k1          = 64'h0000_0000_0000_0000;

        pred_launch    = 1'b0;
        pred_fwd_start = 1'b0;
        pred_ref_start = 1'b0;
        pred_ctr       = 64'd0;
        pred_fb        = 64'd0;
        pred_last_O    = 64'd0;
        pred_ready     = 1'b0;
        pred_fwd_c_latched = 64'd0;
        pred_ref_c_latched = 64'd0;
        pred_fwd_got   = 1'b0;
        pred_ref_got   = 1'b0;

        pass_cnt       = 0;
        fail_cnt       = 0;

        fd             = 0;
        enable_log     = 0;
        enable_vcd     = 0;

        cyc_count      = 0;
        cyc_at_start   = 0;
        cyc_at_valid   = 0;
        acc_latency    = 0;
        lat_samples    = 0;

        // ---- Plusargs -------------------------------------------------------
        // +N=<blocks>              (default 20)
        // +K0=<hex64> +K1=<hex64>
        // +CTR=<hex64> +FB=<hex64>
        // +LOG=1  (write outputs to parc_out.txt)
        // +VCD=1  (dump waves to parc_single_tb.vcd)
        // ---------------------------------------------------------------------
        NUM_BLOCKS = 20;
        if ($value$plusargs("N=%d", NUM_BLOCKS)) begin
            $display("TB: NUM_BLOCKS = %0d", NUM_BLOCKS);
        end
        if ($value$plusargs("K0=%h", tb_k0)) begin
            $display("TB: K0 = 0x%016h", tb_k0);
        end
        if ($value$plusargs("K1=%h", tb_k1)) begin
            $display("TB: K1 = 0x%016h", tb_k1);
        end
        if ($value$plusargs("CTR=%h", tb_seed_ctr)) begin
            $display("TB: SEED CTR = 0x%016h", tb_seed_ctr);
        end
        if ($value$plusargs("FB=%h", tb_seed_fb)) begin
            $display("TB: SEED FB  = 0x%016h", tb_seed_fb);
        end
        if ($value$plusargs("LOG=%d", enable_log)) begin end
        if ($value$plusargs("VCD=%d", enable_vcd)) begin end

        if (enable_log != 0) begin
            fd = $fopen("parc_out.txt","w");
            if (fd == 0) $display("WARNING: could not open parc_out.txt");
            else         $display("TB: logging outputs to parc_out.txt");
        end

        if (enable_vcd != 0) begin
            $dumpfile("parc_single_tb.vcd");
            $dumpvars(0, tb_parc_rng_single);
        end

        // Reset sequence. Stimulus set right after @(posedge clk) with a
        // blocking assignment races the DUT's own always @(posedge clk)
        // sampling of the same signal on the same edge (simulator-order
        // dependent) -- use nonblocking, matching tb_start's pulse below,
        // so the DUT reliably samples it one cycle later instead of
        // possibly missing it.
        repeat (5) @(posedge clk);
        rst <= 1'b0; @(posedge clk);

        // Load seeds (synchronous)
        tb_load_seed <= 1'b1; @(posedge clk);
        tb_load_seed <= 1'b0;

        // Predictor initial state
        pred_ctr <= tb_seed_ctr;
        pred_fb  <= tb_seed_fb;

        // Small settle
        repeat (2) @(posedge clk);

        // Main loop
        for (i = 0; i < NUM_BLOCKS; i = i + 1) begin
            // Launch DUT and predictor same cycle
            tb_start     <= 1'b1;
            pred_launch  <= 1'b1;
            cyc_at_start <= cyc_count;
            @(posedge clk);
            tb_start     <= 1'b0;
            pred_launch  <= 1'b0;

            // Wait predictor to produce expected O_i
            wait_pred_block();

            // Wait for DUT valid, then compare
            wait (dut_valid === 1'b1);
            cyc_at_valid = cyc_count;
            acc_latency  = acc_latency + (cyc_at_valid - cyc_at_start);
            lat_samples  = lat_samples + 1;

            compare_block(dut_out, pred_last_O, i);

            // Optional file log
            if (fd != 0) begin
                $fdisplay(fd, "%016h", dut_out);
            end

            @(posedge clk);
        end

        // Summary
        $display("============================================================");
        $display("PARC SINGLE TB SUMMARY: PASS=%0d  FAIL=%0d  (Total=%0d)", pass_cnt, fail_cnt, NUM_BLOCKS);
        if (lat_samples > 0)
            $display("Average latency (start->valid): %0d cycles", acc_latency/lat_samples);
        $display("============================================================");
        if (fail_cnt == 0) $display("TB RESULT: PASS");
        else               $display("TB RESULT: FAIL");

        if (fd != 0) $fclose(fd);
        $finish;
    end

    // -------------------------------------------------------------------------
    // Predictor control:
    //  - On pred_launch, start both PRINCE cores with plaintext Ci.
    //  - Latch results on done; when both ready:
    //      Oi = fwd ^ F_{i-1}
    //      Fi = ref ^ Oi
    //      Ci <- Ci + 1
    //      pred_ready pulse
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (rst) begin
            pred_fwd_start     <= 1'b0;
            pred_ref_start     <= 1'b0;
            pred_fwd_c_latched <= 64'd0;
            pred_ref_c_latched <= 64'd0;
            pred_fwd_got       <= 1'b0;
            pred_ref_got       <= 1'b0;
            pred_last_O        <= 64'd0;
            pred_ready         <= 1'b0;
        end else begin
            pred_fwd_start <= 1'b0;
            pred_ref_start <= 1'b0;
            pred_ready     <= 1'b0;

            if (pred_launch) begin
                pred_fwd_start <= 1'b1;
                pred_ref_start <= 1'b1;
                pred_fwd_got   <= 1'b0;
                pred_ref_got   <= 1'b0;
            end

            if (pred_fwd_done) begin
                pred_fwd_c_latched <= pred_fwd_c;
                pred_fwd_got       <= 1'b1;
            end

            if (pred_ref_done) begin
                pred_ref_c_latched <= pred_ref_c;
                pred_ref_got       <= 1'b1;
            end

            if (pred_fwd_got && pred_ref_got) begin
                pred_last_O <= (pred_fwd_c_latched ^ pred_fb);
                pred_fb     <= (pred_ref_c_latched ^ (pred_fwd_c_latched ^ pred_fb));
                pred_ctr    <= pred_ctr + 64'd1;
                pred_ready  <= 1'b1;

                // clear for next block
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
