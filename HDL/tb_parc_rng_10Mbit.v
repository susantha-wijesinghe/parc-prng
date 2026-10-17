// tb_parc_rng_10Mbit.v - 10 Mbit output-stream testbench, PARC single-core
// Author: W.A. Susantha Wijesinghe
// Email: susantha@wyb.ac.lk
// Date: 15/10/2026
// SPDX-License-Identifier: MIT

`timescale 1ns/1ps

// -----------------------------------------------------------------------------
// Testbench: Generate 10 Mbit output stream from PARC RNG (single-core)
// Dumps binary file "parc_rng_10Mbit.bin"
// - Pure Verilog-2005
// - 10 Mbit = 10_000_000 bits = 1_250_000 bytes = 156_250 64-bit blocks
// -----------------------------------------------------------------------------
module tb_parc_rng_10Mbit;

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

    // File handling
    integer fd;
    integer block_count;
    integer TOTAL_BLOCKS;

    // Local parameters
    localparam OUTPUT_BITS = 100_000_000;          // 10 Mbit
    localparam BITS_PER_BLOCK = 64;
    localparam BYTES_PER_BLOCK = 8;

    // Total 64-bit blocks required
    initial TOTAL_BLOCKS = (OUTPUT_BITS + BITS_PER_BLOCK - 1) / BITS_PER_BLOCK;

    // -------------------------------------------------------------------------
    // Clock: 100 MHz
    // -------------------------------------------------------------------------
    initial begin
        clk = 1'b0;
        forever #5 clk = ~clk;
    end

    // -------------------------------------------------------------------------
    // DUT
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
    // Stimulus and dump logic
    // -------------------------------------------------------------------------
    initial begin
        // Defaults
        rst          = 1'b1;
        tb_start     = 1'b0;
        tb_load_seed = 1'b0;

        tb_seed_ctr  = 64'h0000_0000_0000_0000;
        tb_seed_fb   = 64'h0000_0000_0000_0000;
        tb_k0        = 64'h0000_0000_0000_0000;
        tb_k1        = 64'h0000_0000_0000_0000;

        block_count  = 0;

        // Reset sequence
        repeat (5) @(posedge clk);
        rst = 1'b0;
        @(posedge clk);

        // Load seeds synchronously
        tb_load_seed = 1'b1; @(posedge clk);
        tb_load_seed = 1'b0;

        // Open binary file for writing
        fd = $fopen("parc_rng_100Mbit_.bin", "wb");
        if (fd == 0) begin
            $display("ERROR: Could not open output file!");
            $finish;
        end

        $display("------------------------------------------------------------");
        $display("Generating %0d bits (%0d blocks of 64 bits)...",
                 OUTPUT_BITS, TOTAL_BLOCKS);
        $display("Output file: parc_rng_10Mbit.bin");
        $display("------------------------------------------------------------");

        // Main generation loop
        while (block_count < TOTAL_BLOCKS) begin
            // Trigger new block when DUT is idle
            if (!dut_busy) begin
                tb_start <= 1'b1;
            end

            @(posedge clk);
            tb_start <= 1'b0;

            // Capture outputs
            if (dut_valid) begin
                // Write 64-bit block to binary file (MSB-first)
                $fwrite(fd, "%c", dut_out[63:56]);
                $fwrite(fd, "%c", dut_out[55:48]);
                $fwrite(fd, "%c", dut_out[47:40]);
                $fwrite(fd, "%c", dut_out[39:32]);
                $fwrite(fd, "%c", dut_out[31:24]);
                $fwrite(fd, "%c", dut_out[23:16]);
                $fwrite(fd, "%c", dut_out[15:8]);
                $fwrite(fd, "%c", dut_out[7:0]);

                block_count = block_count + 1;

                if ((block_count % 10000) == 0)
                    $display("Progress: %0d / %0d blocks written (%.1f %%)",
                             block_count, TOTAL_BLOCKS,
                             (100.0 * block_count) / TOTAL_BLOCKS);
            end
        end

        $display("------------------------------------------------------------");
        $display("Generation complete: %0d 64-bit blocks (%0d bits total)",
                 block_count, block_count * 64);
        $display("Output written to parc_rng_10Mbit.bin");
        $display("------------------------------------------------------------");

        $fclose(fd);
        $finish;
    end

endmodule
