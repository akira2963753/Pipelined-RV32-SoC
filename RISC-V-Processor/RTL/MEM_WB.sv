/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    MEM_WB.sv
* Project:      Five-Stage Pipelined RISC-V CPU
* Module:       MEM_WB
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

import CPU_PKG::*;

module MEM_WB (
    input clk,
    input rst_n,
    input stall,
    input flush,
    input mem_wb_t in_data,

    output mem_wb_t out_data
);

    // Held during a stall so that EX can keep forwarding from WB.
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
