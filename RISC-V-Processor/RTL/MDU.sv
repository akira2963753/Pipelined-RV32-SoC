/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    MDU.sv
* Project:      Five-Stage Pipelined RISC-V CPU
* Module:       MDU
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

module MDU (
    input clk,
    input rst_n,
    input start,
    input accept,
    input flush,
    input [2:0] funct3,
    input [31:0] rs1_data,
    input [31:0] rs2_data,

    output logic done,
    output logic [31:0] result
);

    typedef enum logic [2:0] {IDLE, MUL_EXEC, MUL_OUT, DIV_EXEC, DIV_OUT, DONE} state_t;
    state_t state;

    // Multiplier
    logic signed [32:0] mul_src [0:1];
    logic signed [65:0] mul_product;
    logic mul_high;

    // Divider
    logic div_signed;
    logic div_remainder;
    logic negate_quotient;
    logic negate_remainder;
    logic [31:0] divisor;
    logic [31:0] quotient;
    logic [31:0] remainder;
    logic [32:0] partial_remainder;
    logic [32:0] trial_diff;
    logic [4:0] div_cnt;

    assign done = (state == DONE);
    assign div_signed = !funct3[0];
    assign partial_remainder = {remainder, quotient[31]};
    assign trial_diff = partial_remainder - {1'b0, divisor};

    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            state <= IDLE;
            mul_high <= 1'b0;
            div_remainder <= 1'b0;
            negate_quotient <= 1'b0;
            negate_remainder <= 1'b0;
            divisor <= '0;
            quotient <= '0;
            remainder <= '0;
            div_cnt <= '0;
            result <= '0;
        end
        else if(flush) state <= IDLE;
        else begin
            case(state)
                IDLE: begin
                    if(start && !funct3[2]) begin
                        mul_high <= (funct3[1:0] != 2'b00);
                        state <= MUL_EXEC;
                    end
                    else if(start) begin
                        div_remainder <= funct3[1];
                        // Division by zero must return an all-one quotient, so its sign is never flipped.
                        negate_quotient <= div_signed && (rs1_data[31] ^ rs2_data[31]) && (rs2_data != '0);
                        negate_remainder <= div_signed && rs1_data[31];
                        quotient <= (div_signed && rs1_data[31])? -rs1_data : rs1_data;
                        divisor <= (div_signed && rs2_data[31])? -rs2_data : rs2_data;
                        remainder <= '0;
                        div_cnt <= 5'd31;
                        state <= DIV_EXEC;
                    end
                end
                MUL_EXEC: state <= MUL_OUT;
                MUL_OUT: begin
                    result <= (mul_high)? mul_product[63:32] : mul_product[31:0];
                    state <= DONE;
                end
                DIV_EXEC: begin
                    quotient <= {quotient[30:0], !trial_diff[32]};
                    remainder <= (trial_diff[32])? partial_remainder[31:0] : trial_diff[31:0];
                    div_cnt <= div_cnt - 5'd1;
                    if(div_cnt == 5'd0) state <= DIV_OUT;
                end
                DIV_OUT: begin
                    if(div_remainder) result <= (negate_remainder)? -remainder : remainder;
                    else result <= (negate_quotient)? -quotient : quotient;
                    state <= DONE;
                end
                DONE: if(accept) state <= IDLE;
                default: state <= IDLE;
            endcase
        end
    end

    // Reset-free so that the operands and product pack into DSP48 registers.
    always_ff @(posedge clk) begin
        mul_src[0] <= {rs1_data[31] && (funct3[1:0] != 2'b11), rs1_data};
        mul_src[1] <= {rs2_data[31] && !funct3[1], rs2_data};
        mul_product <= mul_src[0] * mul_src[1];
    end

endmodule
