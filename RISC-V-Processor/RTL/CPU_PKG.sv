/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    CPU_PKG.sv
* Project:      Five-Stage Pipelined RISC-V CPU
* Module:       CPU_PKG
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

package CPU_PKG;

    typedef enum logic [1:0] {
        WB_RESULT,
        WB_LOAD,
        WB_CSR
    } wb_sel_t;

    typedef enum logic [3:0] {
        CAUSE_FETCH_MISALIGNED = 4'd0,
        CAUSE_FETCH_ACCESS = 4'd1,
        CAUSE_ILLEGAL = 4'd2,
        CAUSE_BREAKPOINT = 4'd3,
        CAUSE_LOAD_MISALIGNED = 4'd4,
        CAUSE_LOAD_ACCESS = 4'd5,
        CAUSE_STORE_MISALIGNED = 4'd6,
        CAUSE_STORE_ACCESS = 4'd7,
        CAUSE_ECALL_M = 4'd11
    } cause_t;

    typedef struct packed {
        logic [2:0] imm_type;
        logic [1:0] alu_op;
        wb_sel_t wb_sel;
        logic reg_write;
        logic src1_pc;
        logic src2_imm;
        logic uses_rs1;
        logic uses_rs2;
        logic mem_read;
        logic mem_write;
        logic branch;
        logic jump;
        logic jalr;
        logic mdu;
        logic csr;
        logic mret;
        logic fence_i;
        logic ecall;
        logic ebreak;
        logic illegal;
    } ctrl_t;

    typedef struct packed {
        logic valid;
        logic [31:0] pc;
        logic [31:0] predict_pc;
        logic [31:0] instr;
        logic fetch_error;
    } if_id_t;

    typedef struct packed {
        logic valid;
        logic [31:0] pc;
        logic [31:0] predict_pc;
        logic [31:0] instr;
        logic [31:0] rs1_data;
        logic [31:0] rs2_data;
        logic [31:0] imm;
        logic [1:0] forward_a; // [1]: from MEM, [0]: from WB
        logic [1:0] forward_b;
        logic [4:0] alu_ctrl;
        ctrl_t ctrl;
        logic exception;
        cause_t cause;
        logic [31:0] tval;
    } id_ex_t;

    typedef struct packed {
        logic valid;
        logic [31:0] pc;
        logic [31:0] instr;
        logic [31:0] result; // ALU result, link address, MDU result or memory address
        logic [31:0] operand; // Store data or CSR source operand
        ctrl_t ctrl;
        logic exception;
        cause_t cause;
        logic [31:0] tval;
    } ex_mem_t;

    typedef struct packed {
        logic valid;
        logic reg_write;
        logic [4:0] rd_addr;
        logic [31:0] data;
    } mem_wb_t;

endpackage
