/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    Forwarding_Unit.sv
* Project:      Five-Stage Pipelined RISC-V CPU
* Module:       Forwarding_Unit
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

module Forwarding_Unit (
    input [4:0] id_rs1_addr,
    input [4:0] id_rs2_addr,
    input ex_reg_write,
    input [4:0] ex_rd_addr,
    input mem_reg_write,
    input [4:0] mem_rd_addr,

    output logic [1:0] forward_a,
    output logic [1:0] forward_b
);

    logic ex_producer;
    logic mem_producer;

    assign ex_producer = ex_reg_write && (ex_rd_addr != 5'd0);
    assign mem_producer = mem_reg_write && (mem_rd_addr != 5'd0);

    // The younger producer in EX has priority.
    always_comb begin
        forward_a = 2'b00;
        forward_b = 2'b00;
        if(ex_producer && (ex_rd_addr == id_rs1_addr)) forward_a = 2'b10;
        else if(mem_producer && (mem_rd_addr == id_rs1_addr)) forward_a = 2'b01;

        if(ex_producer && (ex_rd_addr == id_rs2_addr)) forward_b = 2'b10;
        else if(mem_producer && (mem_rd_addr == id_rs2_addr)) forward_b = 2'b01;
    end

endmodule
