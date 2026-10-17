// tb_power_dual.v - SAIF activity testbench, PARC dual-core
// Author: W.A. Susantha Wijesinghe
// Email: susantha@wyb.ac.lk
// Date: 15/10/2026
// SPDX-License-Identifier: MIT

`timescale 1ns/1ps

// Activity-source testbench: parc_rng_dual, continuous back-to-back
// block generation. Same key/seed and NUM_BLOCKS as tb_power_single.v for a
// like-for-like activity comparison -- see that file's header for rationale.
module tb_power_dual;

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
        forever #5 clk = ~clk;
    end

    parc_rng_dual dut (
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

        $display("tb_power_dual: generating %0d blocks continuously...", NUM_BLOCKS);

        while (block_count < NUM_BLOCKS) begin
            if (!busy) start <= 1'b1;
            @(posedge clk);
            start <= 1'b0;
            if (valid) block_count = block_count + 1;
        end

        $display("tb_power_dual: done (%0d blocks).", block_count);
        $finish;
    end

endmodule
