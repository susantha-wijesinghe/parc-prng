// tb_ctr_ofb_latency.v - latency testbench, PRINCE-CTR/OFB
// Author: W.A. Susantha Wijesinghe
// Email: susantha@wyb.ac.lk
// Date: 15/10/2026
// SPDX-License-Identifier: MIT

`timescale 1ns/1ps
// -----------------------------------------------------------------------------
// Measure cycles per 64-bit block for prince_ctr.v and prince_ofb.v, same
// method as tb_parc_single_latency.v / tb_parc_dual_latency.v (N back-to-back
// blocks after reset+seed, min/max/avg over N).
// -----------------------------------------------------------------------------
module tb_ctr_ofb_latency;

    reg clk;
    reg rst;
    reg start;
    reg load_seed;
    reg [63:0] seed_ctr, seed_fb;
    reg [63:0] k0, k1;

    wire [63:0] out_ctr;
    wire        valid_ctr, busy_ctr;
    wire [63:0] out_ofb;
    wire        valid_ofb, busy_ofb;

    integer start_cycle, end_cycle, latency;
    integer total_latency, min_latency, max_latency;
    integer cycles;
    integer N, i;

    initial begin
        clk = 0;
        forever #5 clk = ~clk;
    end

    prince_ctr dut_ctr (
        .clk(clk), .rst(rst), .start(start), .load_seed(load_seed),
        .seed_ctr(seed_ctr), .seed_fb(seed_fb), .k0(k0), .k1(k1),
        .out(out_ctr), .valid(valid_ctr), .busy(busy_ctr)
    );

    prince_ofb dut_ofb (
        .clk(clk), .rst(rst), .start(start), .load_seed(load_seed),
        .seed_ctr(seed_ctr), .seed_fb(seed_fb), .k0(k0), .k1(k1),
        .out(out_ofb), .valid(valid_ofb), .busy(busy_ofb)
    );

    always @(posedge clk)
        if (rst) cycles <= 0;
        else     cycles <= cycles + 1;

    task measure;
        input        use_ofb; // 0: ctr, 1: ofb
        input [23:0] label;
        begin
            N = 100;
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

            load_seed = 1; @(posedge clk); load_seed = 0;

            for (i = 0; i < N; i = i + 1) begin
                if (use_ofb) wait (!busy_ofb);
                else         wait (!busy_ctr);
                @(posedge clk);
                start = 1;
                start_cycle = cycles;
                @(posedge clk);
                start = 0;
                if (use_ofb) wait (valid_ofb);
                else         wait (valid_ctr);
                end_cycle = cycles;
                latency = end_cycle - start_cycle;
                total_latency = total_latency + latency;
                if (latency < min_latency) min_latency = latency;
                if (latency > max_latency) max_latency = latency;
                @(posedge clk);
            end

            $display("------------------------------------------------------------");
            $display("%s latency results (N=%0d)", label, N);
            $display("Average latency = %0f cycles", total_latency*1.0/N);
            $display("Minimum latency = %0d cycles", min_latency);
            $display("Maximum latency = %0d cycles", max_latency);
            $display("------------------------------------------------------------");
        end
    endtask

    initial begin
        measure(1'b0, "PRINCE-CTR");
        measure(1'b1, "PRINCE-OFB");
        $finish;
    end
endmodule
