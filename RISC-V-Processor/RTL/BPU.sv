/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    BPU.sv
* Project:      Five-Stage Pipelined RISC-V CPU
* Module:       BPU
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

module BPU (
    input [2:0] funct3,
    input branch,
    input jump,
    input jalr,
    input [31:0] pc,
    input [31:0] predict_pc,
    input [31:0] rs1_data,
    input [31:0] rs2_data,
    input [31:0] imm,

    output logic taken,
    output logic [31:0] target_pc,
    output logic [31:0] next_pc,
    output logic mispredict
);

    logic equal;
    logic less_signed;
    logic less_unsigned;
    logic condition;
    logic [31:0] target_sum;

    assign equal = (rs1_data == rs2_data);
    assign less_signed = ($signed(rs1_data) < $signed(rs2_data));
    assign less_unsigned = (rs1_data < rs2_data);

    always_comb begin
        condition = 1'b0;
        case(funct3)
            3'b000: condition = equal;
            3'b001: condition = !equal;
            3'b100: condition = less_signed;
            3'b101: condition = !less_signed;
            3'b110: condition = less_unsigned;
            3'b111: condition = !less_unsigned;
            default: condition = 1'b0;
        endcase
    end

    assign taken = jump || (branch && condition);
    assign target_sum = ((jalr)? rs1_data : pc) + imm;
    assign target_pc = {target_sum[31:1], target_sum[0] && !jalr};
    assign next_pc = (taken)? target_pc : pc + 32'd4;

    // Comparing the full next PC also catches a stale BTB target.
    assign mispredict = (next_pc != predict_pc);

endmodule
