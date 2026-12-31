/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    RF.sv
* Project:      Five-Stage Pipelined RISC-V CPU
* Module:       RF
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

module RF (
    input clk,
    input rst_n,
    input write_en,
    input [4:0] rs1_addr,
    input [4:0] rs2_addr,
    input [4:0] rd_addr,
    input [31:0] rd_data,

    output logic [31:0] rs1_data,
    output logic [31:0] rs2_data
);

    logic [31:0] GPR [0:31];

    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            for(int i = 0; i < 32; i++) GPR[i] <= '0;
        end
        else if(write_en && (rd_addr != 5'd0)) GPR[rd_addr] <= rd_data;
    end

    // Bypass the write port: WB and ID may access the same register in one cycle.
    always_comb begin
        rs1_data = GPR[rs1_addr];
        rs2_data = GPR[rs2_addr];
        if(write_en && (rd_addr != 5'd0) && (rd_addr == rs1_addr)) rs1_data = rd_data;
        if(write_en && (rd_addr != 5'd0) && (rd_addr == rs2_addr)) rs2_data = rd_data;
    end

endmodule
