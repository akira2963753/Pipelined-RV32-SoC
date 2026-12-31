/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    ALU.sv
* Project:      Five-Stage Pipelined RISC-V CPU
* Module:       ALU
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

`include "SYSTEM_DEF.vh"

module ALU (
    input [31:0] src1,
    input [31:0] src2,
    input [4:0] alu_ctrl,

    output logic [31:0] result
);

    always_comb begin
        result = src1 + src2;
        case(alu_ctrl)
            `ALU_CTRL_SUB: result = src1 - src2;
            `ALU_CTRL_SLL: result = src1 << src2[4:0];
            `ALU_CTRL_SLT: result = {31'd0, $signed(src1) < $signed(src2)};
            `ALU_CTRL_SLTU: result = {31'd0, src1 < src2};
            `ALU_CTRL_XOR: result = src1 ^ src2;
            `ALU_CTRL_SRL: result = src1 >> src2[4:0];
            `ALU_CTRL_SRA: result = $signed(src1) >>> src2[4:0];
            `ALU_CTRL_OR: result = src1 | src2;
            `ALU_CTRL_AND: result = src1 & src2;
            default: result = src1 + src2;
        endcase
    end

endmodule
