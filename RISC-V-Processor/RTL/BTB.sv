/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    BTB.sv
* Project:      Five-Stage Pipelined RISC-V CPU
* Module:       BTB
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

module BTB #(
    parameter int ENTRIES = 64,
    localparam int INDEX_W = $clog2(ENTRIES),
    localparam int TAG_W = 30 - INDEX_W
) (
    input clk,
    input rst_n,
    input [31:2] fetch_pc,
    input update_valid,
    input [31:2] update_pc,
    input [31:2] update_target,
    input update_jump,

    output logic hit,
    output logic hit_jump,
    output logic [31:2] target
);

    logic [ENTRIES-1:0] valid;
    logic [TAG_W-1:0] tag_mem [0:ENTRIES-1];
    logic [31:2] target_mem [0:ENTRIES-1];
    logic jump_mem [0:ENTRIES-1];
    logic [INDEX_W-1:0] fetch_index;
    logic [INDEX_W-1:0] update_index;

    assign fetch_index = fetch_pc[INDEX_W+1:2];
    assign update_index = update_pc[INDEX_W+1:2];

    assign hit = valid[fetch_index] && (tag_mem[fetch_index] == fetch_pc[31:INDEX_W+2]);
    assign hit_jump = jump_mem[fetch_index];
    assign target = target_mem[fetch_index];

    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) valid <= '0;
        else if(update_valid) valid[update_index] <= 1'b1;
    end

    // Kept out of the reset block so that the arrays map to distributed RAM.
    always_ff @(posedge clk) begin
        if(update_valid) begin
            tag_mem[update_index] <= update_pc[31:INDEX_W+2];
            target_mem[update_index] <= update_target;
            jump_mem[update_index] <= update_jump;
        end
    end

endmodule
