/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    ALU_Control.sv
* Project:      Five-Stage Pipelined RISC-V CPU
* Module:       ALU_Control
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

`include "SYSTEM_DEF.vh"

module ALU_Control (
    input [1:0] alu_op,
    input [2:0] funct3,
    input funct7_alt,

    output logic [4:0] alu_ctrl
);

    always_comb begin
        alu_ctrl = `ALU_CTRL_ADD;
        if((alu_op == `ALU_OP_R_TYPE) || (alu_op == `ALU_OP_I_TYPE)) begin
            case(funct3)
                // ADDI has no SUB counterpart: instr[30] is part of its immediate.
                3'b000: alu_ctrl = (funct7_alt && (alu_op == `ALU_OP_R_TYPE))? `ALU_CTRL_SUB : `ALU_CTRL_ADD;
                3'b001: alu_ctrl = `ALU_CTRL_SLL;
                3'b010: alu_ctrl = `ALU_CTRL_SLT;
                3'b011: alu_ctrl = `ALU_CTRL_SLTU;
                3'b100: alu_ctrl = `ALU_CTRL_XOR;
                3'b101: alu_ctrl = (funct7_alt)? `ALU_CTRL_SRA : `ALU_CTRL_SRL;
                3'b110: alu_ctrl = `ALU_CTRL_OR;
                default: alu_ctrl = `ALU_CTRL_AND;
            endcase
        end
    end

endmodule
