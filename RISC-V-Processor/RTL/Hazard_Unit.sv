/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    Hazard_Unit.sv
* Project:      Five-Stage Pipelined RISC-V CPU
* Module:       Hazard_Unit
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

module Hazard_Unit (
    input id_uses_rs1,
    input id_uses_rs2,
    input [4:0] id_rs1_addr,
    input [4:0] id_rs2_addr,
    input ex_late_result,
    input [4:0] ex_rd_addr,

    output logic load_use_stall
);

    logic rs1_match;
    logic rs2_match;

    assign rs1_match = id_uses_rs1 && (id_rs1_addr == ex_rd_addr);
    assign rs2_match = id_uses_rs2 && (id_rs2_addr == ex_rd_addr);

    // Load and CSR data only exist at the end of MEM, so they cannot be
    // forwarded to the instruction right behind them.
    assign load_use_stall = ex_late_result && (ex_rd_addr != 5'd0) && (rs1_match || rs2_match);

endmodule
