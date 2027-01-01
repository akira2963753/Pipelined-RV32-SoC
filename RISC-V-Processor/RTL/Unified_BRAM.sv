/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    Unified_BRAM.sv
* Project:      Five-Stage Pipelined RISC-V CPU
* Module:       Unified_BRAM
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

module Unified_BRAM #(
    parameter int DEPTH = 49152,
    parameter INIT_FILE = "",
    localparam int ADDR_W = $clog2(DEPTH)
) (
    input clk,
    input port_a_en,
    input [ADDR_W-1:0] port_a_addr,
    input port_b_en,
    input [3:0] port_b_we,
    input [ADDR_W-1:0] port_b_addr,
    input [31:0] port_b_wdata,

    output logic [31:0] port_a_rdata,
    output logic [31:0] port_b_rdata
);

    // Vivado rounds one array up to a power of two, so the memory is built from
    // 64 KiB banks. 192 KiB then takes 48 block RAMs instead of 64.
    localparam int BANK_DEPTH = 16384;
    localparam int BANK_ADDR_W = $clog2(BANK_DEPTH);
    localparam int BANKS = (DEPTH + BANK_DEPTH - 1) / BANK_DEPTH;
    localparam int BANK_SEL_W = ADDR_W - BANK_ADDR_W;

    logic [BANK_SEL_W-1:0] port_a_bank;
    logic [BANK_SEL_W-1:0] port_b_bank;
    logic [BANK_SEL_W-1:0] port_a_read_bank;
    logic [BANK_SEL_W-1:0] port_b_read_bank;
    logic [31:0] port_a_bank_rdata [0:BANKS-1];
    logic [31:0] port_b_bank_rdata [0:BANKS-1];

    assign port_a_bank = port_a_addr[ADDR_W-1:BANK_ADDR_W];
    assign port_b_bank = port_b_addr[ADDR_W-1:BANK_ADDR_W];

    // Port A serves instruction refills and never writes. A same-cycle write
    // to the word it reads returns undefined data, which is why software must
    // execute FENCE.I before running modified code.
    generate
        for(genvar b = 0; b < BANKS; b++) begin : BANK
            (* ram_style = "block" *) logic [31:0] mem [0:BANK_DEPTH-1];

            // One file per bank, <INIT_FILE>_<bank>.hex: Vivado ignores initial
            // contents that are copied from another array.
            if(INIT_FILE != "") begin : INIT
                localparam logic [7:0] BANK_DIGIT = "0" + b;

                initial $readmemh({INIT_FILE, "_", BANK_DIGIT, ".hex"}, mem);
            end

            always_ff @(posedge clk) begin
                if(port_a_en && (port_a_bank == b)) port_a_bank_rdata[b] <= mem[port_a_addr[BANK_ADDR_W-1:0]];
            end

            always_ff @(posedge clk) begin
                if(port_b_en && (port_b_bank == b)) begin
                    for(int i = 0; i < 4; i++) begin
                        if(port_b_we[i]) mem[port_b_addr[BANK_ADDR_W-1:0]][i*8 +: 8] <= port_b_wdata[i*8 +: 8];
                    end
                    port_b_bank_rdata[b] <= mem[port_b_addr[BANK_ADDR_W-1:0]];
                end
            end
        end
    endgenerate

    always_ff @(posedge clk) begin
        if(port_a_en) port_a_read_bank <= port_a_bank;
        if(port_b_en) port_b_read_bank <= port_b_bank;
    end

    assign port_a_rdata = port_a_bank_rdata[port_a_read_bank];
    assign port_b_rdata = port_b_bank_rdata[port_b_read_bank];

endmodule
