/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    LDU.sv
* Project:      Five-Stage Pipelined RISC-V CPU
* Module:       LDU
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

module LDU (
    input [2:0] funct3,
    input [1:0] byte_offset,
    input [31:0] mem_data,

    output logic [31:0] load_data
);

    logic [31:0] shifted_data;

    // The cache always returns the aligned word that contains the address.
    assign shifted_data = mem_data >> {byte_offset, 3'b000};

    always_comb begin
        load_data = shifted_data;
        case(funct3)
            3'b000: load_data = {{24{shifted_data[7]}}, shifted_data[7:0]};
            3'b001: load_data = {{16{shifted_data[15]}}, shifted_data[15:0]};
            3'b100: load_data = {24'd0, shifted_data[7:0]};
            3'b101: load_data = {16'd0, shifted_data[15:0]};
            default: load_data = shifted_data;
        endcase
    end

endmodule
