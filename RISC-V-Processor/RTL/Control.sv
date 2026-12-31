/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    Control.sv
* Project:      Five-Stage Pipelined RISC-V CPU
* Module:       Control
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

`include "SYSTEM_DEF.vh"

import CPU_PKG::*;

module Control (
    input [31:0] instr,

    output ctrl_t ctrl
);

    localparam logic [31:0] INSTR_ECALL = 32'h0000_0073;
    localparam logic [31:0] INSTR_EBREAK = 32'h0010_0073;
    localparam logic [31:0] INSTR_MRET = 32'h3020_0073;
    localparam logic [31:0] INSTR_WFI = 32'h1050_0073;
    localparam logic [6:0] OPCODE_MISC_MEM = 7'b0001111;

    logic [2:0] funct3;
    logic [6:0] funct7;

    assign funct3 = instr[14:12];
    assign funct7 = instr[31:25];

    always_comb begin
        ctrl = '0;
        ctrl.wb_sel = WB_RESULT;
        case(instr[6:0])
            `R_TYPE: begin
                ctrl.alu_op = `ALU_OP_R_TYPE;
                ctrl.reg_write = 1'b1;
                ctrl.uses_rs1 = 1'b1;
                ctrl.uses_rs2 = 1'b1;
                ctrl.mdu = (funct7 == 7'b0000001);
                ctrl.illegal = (funct7 != 7'b0000000) && (funct7 != 7'b0000001) &&
                               !((funct7 == 7'b0100000) && ((funct3 == 3'b000) || (funct3 == 3'b101)));
            end
            `I_TYPE_ALU: begin
                ctrl.imm_type = `I_TYPE_IMM;
                ctrl.alu_op = `ALU_OP_I_TYPE;
                ctrl.reg_write = 1'b1;
                ctrl.src2_imm = 1'b1;
                ctrl.uses_rs1 = 1'b1;
                if(funct3 == 3'b001) ctrl.illegal = (funct7 != 7'b0000000);
                else if(funct3 == 3'b101) ctrl.illegal = (funct7 != 7'b0000000) && (funct7 != 7'b0100000);
            end
            `I_TYPE_LOAD: begin
                ctrl.imm_type = `I_TYPE_IMM;
                ctrl.wb_sel = WB_LOAD;
                ctrl.reg_write = 1'b1;
                ctrl.src2_imm = 1'b1;
                ctrl.uses_rs1 = 1'b1;
                ctrl.mem_read = 1'b1;
                ctrl.illegal = (funct3 == 3'b011) || (funct3 == 3'b110) || (funct3 == 3'b111);
            end
            `S_TYPE: begin
                ctrl.imm_type = `S_TYPE_IMM;
                ctrl.src2_imm = 1'b1;
                ctrl.uses_rs1 = 1'b1;
                ctrl.uses_rs2 = 1'b1;
                ctrl.mem_write = 1'b1;
                ctrl.illegal = (funct3 > 3'b010);
            end
            `B_TYPE: begin
                ctrl.imm_type = `B_TYPE_IMM;
                ctrl.uses_rs1 = 1'b1;
                ctrl.uses_rs2 = 1'b1;
                ctrl.branch = 1'b1;
                ctrl.illegal = (funct3 == 3'b010) || (funct3 == 3'b011);
            end
            `J_TYPE_JAL: begin
                ctrl.imm_type = `J_TYPE_IMM;
                ctrl.reg_write = 1'b1;
                ctrl.jump = 1'b1;
            end
            `I_TYPE_JALR: begin
                ctrl.imm_type = `I_TYPE_IMM;
                ctrl.reg_write = 1'b1;
                ctrl.uses_rs1 = 1'b1;
                ctrl.jump = 1'b1;
                ctrl.jalr = 1'b1;
                ctrl.illegal = (funct3 != 3'b000);
            end
            `U_TYPE_LUI: begin
                ctrl.imm_type = `U_TYPE_IMM;
                ctrl.reg_write = 1'b1;
                ctrl.src2_imm = 1'b1;
            end
            `U_TYPE_AUIPC: begin
                ctrl.imm_type = `U_TYPE_IMM;
                ctrl.reg_write = 1'b1;
                ctrl.src1_pc = 1'b1;
                ctrl.src2_imm = 1'b1;
            end
            // FENCE needs no action: every load and store completes in MEM
            // before a younger instruction can access memory.
            OPCODE_MISC_MEM: begin
                ctrl.fence_i = (funct3 == 3'b001);
                ctrl.illegal = (funct3 != 3'b000) && (funct3 != 3'b001);
            end
            `I_TYPE_CSR: begin
                if(funct3 == 3'b000) begin
                    ctrl.ecall = (instr == INSTR_ECALL);
                    ctrl.ebreak = (instr == INSTR_EBREAK);
                    ctrl.mret = (instr == INSTR_MRET);
                    ctrl.illegal = !ctrl.ecall && !ctrl.ebreak && !ctrl.mret && (instr != INSTR_WFI);
                end
                else begin
                    ctrl.wb_sel = WB_CSR;
                    ctrl.reg_write = 1'b1;
                    ctrl.uses_rs1 = !funct3[2];
                    ctrl.csr = 1'b1;
                    ctrl.illegal = (funct3 == 3'b100);
                end
            end
            default: ctrl.illegal = 1'b1;
        endcase
    end

endmodule
