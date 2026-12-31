/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    EX_MEM.sv
* Project:      Five-Stage Pipelined RISC-V CPU
* Module:       EX_MEM
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

import CPU_PKG::*;

module EX_MEM (
    input clk,
    input rst_n,
    input stall,
    input flush,
    input ex_mem_t in_data,

    output ex_mem_t out_data
);

    // Flush is only raised on an advancing cycle, so it never drops a stalled instruction.
    // Every consumer checks valid, so a flush clears nothing else. This keeps
    // the late redirect signal off the enables and data of the wide packet.
    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) out_data <= '0;
        else begin
            if(!stall) out_data <= in_data;
            if(flush) out_data.valid <= 1'b0;
        end
    end

endmodule
