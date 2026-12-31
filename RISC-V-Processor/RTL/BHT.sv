/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    BHT.sv
* Project:      Five-Stage Pipelined RISC-V CPU
* Module:       BHT
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

module BHT #(
    parameter int ENTRIES = 64,
    localparam int INDEX_W = $clog2(ENTRIES)
) (
    input clk,
    input rst_n,
    input [INDEX_W-1:0] fetch_index,
    input update_valid,
    input [INDEX_W-1:0] update_index,
    input update_taken,

    output logic predict_taken
);

    logic [1:0] counter [0:ENTRIES-1];

    assign predict_taken = counter[fetch_index][1];

    // Only a resolved branch trains the counter. Every other EX cycle must
    // leave it alone, otherwise stalls decay it back to not-taken.
    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            for(int i = 0; i < ENTRIES; i++) counter[i] <= 2'b01;
        end
        else if(update_valid) begin
            if(update_taken && (counter[update_index] != 2'b11)) counter[update_index] <= counter[update_index] + 2'd1;
            else if(!update_taken && (counter[update_index] != 2'b00)) counter[update_index] <= counter[update_index] - 2'd1;
        end
    end

endmodule
