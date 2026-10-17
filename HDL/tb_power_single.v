// tb_power_single.v - SAIF activity testbench, PARC single-core
// Author: W.A. Susantha Wijesinghe
// Email: susantha@wyb.ac.lk
// Date: 15/10/2026
// SPDX-License-Identifier: MIT

`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// Activity-source testbench: parc_rng_single, continuous back-to-back
// block generation (the continuous-generation assumption used for the
// power figures) under a generic, non-degenerate key/seed
// -- same values as fixtures/cross_check_case_a.txt, chosen so the counter
// and feedback registers exercise realistic bit patterns rather than the
// all-zero degenerate case. Used only as the stimulus for a post-implementation
// timing (SDF-annotated) simulation; SAIF logging (open_saif/log_saif/
// close_saif) is driven from the Vivado Tcl flow around this testbench, not
// from within it -- see vivado/run_power_flow.tcl.
//
// NUM_BLOCKS is sized to be representative of steady-state operation while
// keeping the timing-annotated simulation tractable (~10^4-10^5 cycles);
// it is not a statistical-quality run and is not meant to be.
// -----------------------------------------------------------------------------
module tb_power_single;

    localparam NUM_BLOCKS = 2000;

    reg clk;
    reg rst;
    reg start, load_seed;
    reg [63:0] seed_ctr, seed_fb, k0, k1;

    wire [63:0] out;
    wire        valid, busy;

    integer block_count;

    initial begin
        clk = 1'b0;
        forever #5 clk = ~clk;   // 100 MHz target clock
    end

    parc_rng_single dut (
        .clk       (clk),
        .rst       (rst),
        .start     (start),
        .load_seed (load_seed),
        .seed_ctr  (seed_ctr),
        .seed_fb   (seed_fb),
        .k0        (k0),
        .k1        (k1),
        .out       (out),
        .valid     (valid),
        .busy      (busy)
    );

    initial begin
        rst        = 1'b1;
        start      = 1'b0;
        load_seed  = 1'b0;
        seed_ctr   = 64'h0000_0000_0000_0005;
        seed_fb    = 64'h0000_0000_deadbeef;
        k0         = 64'h0123456789abcdef;
        k1         = 64'hfedcba9876543210;
        block_count = 0;

        repeat (5) @(posedge clk);
        rst = 1'b0;
        @(posedge clk);

        load_seed = 1'b1; @(posedge clk);
        load_seed = 1'b0;

        $display("tb_power_single: generating %0d blocks continuously...", NUM_BLOCKS);

        while (block_count < NUM_BLOCKS) begin
            if (!busy) start <= 1'b1;
            @(posedge clk);
            start <= 1'b0;
            if (valid) block_count = block_count + 1;
        end

        $display("tb_power_single: done (%0d blocks).", block_count);
        $finish;
    end

endmodule
