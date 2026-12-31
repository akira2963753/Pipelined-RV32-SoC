/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    IF_ID.sv
* Project:      Five-Stage Pipelined RISC-V CPU
* Module:       IF_ID
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

import CPU_PKG::*;

module IF_ID (
    input clk,
    input rst_n,
    input stall,
    input flush,
    input if_id_t in_data,

    output if_id_t out_data
);

    // Flush has priority because a redirect may arrive while decode is stalled.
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
