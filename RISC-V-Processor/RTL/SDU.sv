/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    SDU.sv
* Project:      Five-Stage Pipelined RISC-V CPU
* Module:       SDU
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

module SDU (
    input [1:0] size,
    input [1:0] byte_offset,
    input [31:0] rs2_data,

    output logic [31:0] store_data,
    output logic [3:0] store_strb
);

    logic [3:0] size_strb;

    always_comb begin
        size_strb = 4'b1111;
        case(size)
            2'b00: size_strb = 4'b0001;
            2'b01: size_strb = 4'b0011;
            default: size_strb = 4'b1111;
        endcase
    end

    assign store_data = rs2_data << {byte_offset, 3'b000};
    assign store_strb = size_strb << byte_offset;

endmodule
