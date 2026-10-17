// tb_prince_enc.v - PRINCE core test-vector testbench
// Author: W.A. Susantha Wijesinghe
// Email: susantha@wyb.ac.lk
// Date: 15/10/2026
// SPDX-License-Identifier: MIT

`timescale 1ns/1ps

module tb_prince_enc;
    reg         clk = 0, rst = 1, start = 0, reflect = 0;
    reg  [63:0] P, K0, K1;
    wire [63:0] C;
    wire        busy, done;

    prince_enc dut(.clk(clk), .rst(rst), .start(start), .reflect(reflect), .p(P), .k0(K0), .k1(K1), .c(C), .busy(busy), .done(done));

    always #5 clk = ~clk;

    task run_tv;
        input [63:0] p, k0, k1, cexp;
        begin
            @(negedge clk);
            P = p; K0 = k0; K1 = k1; start = 1;
            @(negedge clk); start = 0;
            wait(done);
            #1;
            if (C !== cexp) begin
                $display("FAIL: P=%016h K0=%016h K1=%016h -> C=%016h (exp=%016h)", p,k0,k1,C,cexp);
            end else begin
                $display("PASS: P=%016h -> C=%016h", p, C);
            end
        end
    endtask

    initial begin
        // reset
        repeat(4) @(negedge clk);
        rst = 0;

        // Official PRINCE test vectors
        run_tv(64'h0000000000000000, 64'h0000000000000000, 64'h0000000000000000, 64'h818665aa0d02dfda);
        run_tv(64'hffffffffffffffff, 64'h0000000000000000, 64'h0000000000000000, 64'h604ae6ca03c20ada);
        run_tv(64'h0000000000000000, 64'hffffffffffffffff, 64'h0000000000000000, 64'h9fb51935fc3df524);
        run_tv(64'h0000000000000000, 64'h0000000000000000, 64'hffffffffffffffff, 64'h78a54cbe737bb7ef);
        run_tv(64'h0123456789abcdef, 64'h0000000000000000, 64'hfedcba9876543210, 64'hae25ad3ca8fa9ccf);

        $display("TB done.");
        $finish;
    end
endmodule
