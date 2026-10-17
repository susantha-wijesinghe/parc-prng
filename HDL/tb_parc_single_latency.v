// tb_parc_single_latency.v - latency testbench, PARC single-core
// Author: W.A. Susantha Wijesinghe
// Email: susantha@wyb.ac.lk
// Date: 15/10/2026
// SPDX-License-Identifier: MIT

`timescale 1ns/1ps
// -----------------------------------------------------------------------------
// Measure cycles per 64-bit block for parc_rng_single.v
// -----------------------------------------------------------------------------
module tb_parc_single_latency;

    reg clk;
    reg rst;
    reg start;
    reg load_seed;
    reg [63:0] seed_ctr;
    reg [63:0] seed_fb;
    reg [63:0] k0, k1;

    wire [63:0] out;
    wire valid;
    wire busy;

    integer start_cycle, end_cycle, latency;
    integer total_latency, min_latency, max_latency;
    integer cycles;
    integer N, i;

    // Clock generation (100 MHz)
    initial begin
        clk = 0;
        forever #5 clk = ~clk;
    end

    // DUT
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

    // Cycle counter
    always @(posedge clk)
        if (rst) cycles <= 0;
        else     cycles <= cycles + 1;

    // Stimulus
    initial begin
        N = 100; // number of measurements
        rst = 1; start = 0; load_seed = 0;
        seed_ctr = 64'h0000_0000_0000_0000;
        seed_fb  = 64'h0000_0000_0000_0000;
        k0 = 64'h0000_0000_0000_0000;
        k1 = 64'h0000_0000_0000_0000;
        total_latency = 0;
        min_latency = 1_000_000;
        max_latency = 0;

        repeat (5) @(posedge clk);
        rst = 0;
        @(posedge clk);

        // Load seeds
        load_seed = 1; @(posedge clk); load_seed = 0;

        for (i=0; i<N; i=i+1) begin
            // Wait until not busy
            wait(!busy);
            @(posedge clk);
            start = 1;
            start_cycle = cycles;
            @(posedge clk);
            start = 0;
            wait(valid);
            end_cycle = cycles;
            latency = end_cycle - start_cycle;
            total_latency = total_latency + latency;
            if (latency < min_latency) min_latency = latency;
            if (latency > max_latency) max_latency = latency;
            $display("Block %0d latency = %0d cycles", i, latency);
            @(posedge clk);
        end

        $display("------------------------------------------------------------");
        $display("Single-core PARC latency results (N=%0d)", N);
        $display("Average latency = %0f cycles", total_latency*1.0/N);
        $display("Minimum latency = %0d cycles", min_latency);
        $display("Maximum latency = %0d cycles", max_latency);
        $display("------------------------------------------------------------");
        $finish;
    end
endmodule
