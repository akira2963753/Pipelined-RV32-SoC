/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    CSR.sv
* Project:      Five-Stage Pipelined RISC-V CPU
* Module:       CSR
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

import CPU_PKG::*;

module CSR (
    input clk,
    input rst_n,
    input access,
    input commit,
    input [11:0] addr,
    input [2:0] funct3,
    input [4:0] rs1_field,
    input [31:0] rs1_data,
    input retire,
    input trap,
    input [31:0] trap_pc,
    input cause_t trap_cause,
    input [31:0] trap_value,
    input mret,

    output logic illegal,
    output logic [31:0] read_data,
    output logic [31:0] trap_vector,
    output logic [31:0] return_pc
);

    localparam logic [31:0] MISA_VALUE = 32'h4000_1100; // RV32, I and M

    logic mstatus_mie;
    logic mstatus_mpie;
    logic [31:2] mtvec_base;
    logic [31:0] mscratch;
    logic [31:2] mepc;
    logic mcause_interrupt;
    logic [4:0] mcause_code;
    logic [31:0] mtval;
    logic [63:0] mcycle;
    logic [63:0] minstret;
    logic inhibit_cycle;
    logic inhibit_instret;

    logic exists;
    logic write_request;
    logic write_en;
    logic [31:0] operand;
    logic [31:0] write_data;

    //=============================================================
    //                          CSR Read
    //=============================================================
    always_comb begin
        read_data = '0;
        exists = 1'b1;
        case(addr) inside
            12'h300: read_data = {19'd0, 2'b11, 3'd0, mstatus_mpie, 3'd0, mstatus_mie, 3'd0};
            12'h301: read_data = MISA_VALUE;
            12'h305: read_data = {mtvec_base, 2'b00};
            12'h320: read_data = {29'd0, inhibit_instret, 1'b0, inhibit_cycle};
            12'h340: read_data = mscratch;
            12'h341: read_data = {mepc, 2'b00};
            12'h342: read_data = {mcause_interrupt, 26'd0, mcause_code};
            12'h343: read_data = mtval;
            // The platform time base advances once per core clock.
            12'hB00, 12'hC00, 12'hC01: read_data = mcycle[31:0];
            12'hB80, 12'hC80, 12'hC81: read_data = mcycle[63:32];
            12'hB02, 12'hC02: read_data = minstret[31:0];
            12'hB82, 12'hC82: read_data = minstret[63:32];
            // mie, mstatush, mip, machine ID and mhpm registers are read-only zero.
            12'h304, 12'h310, 12'h344, [12'hF11:12'hF15], [12'h323:12'h33F],
            [12'hB03:12'hB1F], [12'hB83:12'hB9F]: read_data = '0;
            default: exists = 1'b0;
        endcase
    end

    //=============================================================
    //                          CSR Write
    //=============================================================
    // CSRRS/CSRRC with a zero rs1 field must not count as a write.
    assign write_request = (funct3[1:0] == 2'b01) || (rs1_field != 5'd0);
    assign illegal = access && (!exists || (write_request && (addr[11:10] == 2'b11)));
    assign write_en = access && commit && write_request && !illegal;
    assign operand = (funct3[2])? {27'd0, rs1_field} : rs1_data;

    always_comb begin
        write_data = operand;
        case(funct3[1:0])
            2'b10: write_data = read_data | operand;
            2'b11: write_data = read_data & ~operand;
            default: write_data = operand;
        endcase
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            mstatus_mie <= 1'b0;
            mstatus_mpie <= 1'b0;
            mtvec_base <= '0;
            mscratch <= '0;
            mepc <= '0;
            mcause_interrupt <= 1'b0;
            mcause_code <= '0;
            mtval <= '0;
            inhibit_cycle <= 1'b0;
            inhibit_instret <= 1'b0;
        end
        else if(trap) begin
            mstatus_mpie <= mstatus_mie;
            mstatus_mie <= 1'b0;
            mepc <= trap_pc[31:2];
            mcause_interrupt <= 1'b0;
            mcause_code <= {1'b0, trap_cause};
            mtval <= trap_value;
        end
        else if(mret) begin
            mstatus_mie <= mstatus_mpie;
            mstatus_mpie <= 1'b1;
        end
        else if(write_en) begin
            case(addr)
                12'h300: begin
                    mstatus_mie <= write_data[3];
                    mstatus_mpie <= write_data[7];
                end
                12'h305: mtvec_base <= write_data[31:2];
                12'h320: begin
                    inhibit_cycle <= write_data[0];
                    inhibit_instret <= write_data[2];
                end
                12'h340: mscratch <= write_data;
                12'h341: mepc <= write_data[31:2];
                12'h342: begin
                    mcause_interrupt <= write_data[31];
                    mcause_code <= write_data[4:0];
                end
                12'h343: mtval <= write_data;
                default: ;
            endcase
        end
    end

    //=============================================================
    //                      Machine Counters
    //=============================================================
    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) mcycle <= '0;
        else if(write_en && (addr == 12'hB00)) mcycle[31:0] <= write_data;
        else if(write_en && (addr == 12'hB80)) mcycle[63:32] <= write_data;
        else if(!inhibit_cycle) mcycle <= mcycle + 64'd1;
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) minstret <= '0;
        else if(write_en && (addr == 12'hB02)) minstret[31:0] <= write_data;
        else if(write_en && (addr == 12'hB82)) minstret[63:32] <= write_data;
        else if(retire && !inhibit_instret) minstret <= minstret + 64'd1;
    end

    assign trap_vector = {mtvec_base, 2'b00};
    assign return_pc = {mepc, 2'b00};

endmodule
