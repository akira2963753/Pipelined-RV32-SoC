/******************************************************************************
* Copyright (C) 2027 Marco
*
* File Name:    AXI4_UART.sv
* Project:      Five-Stage Pipelined RISC-V CPU
* Module:       AXI4_UART
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

import AXI4_PKG::*;

// Transmit-only UART, 8 data bits, no parity, 1 stop bit. A write waits until
// the previous byte has been sent, so software needs no status register. The
// data cache would keep a stale copy of one, because it caches every load.
module AXI4_UART #(
    parameter int CLKS_PER_BIT = 2170,
    parameter int ID_W = 4
) (
    input ACLK,
    input ARESETn,
    input [ID_W-1:0] AW_ID,
    input AW_VALID,
    input [7:0] W_DATA,
    input W_STRB,
    input W_VALID,
    input B_READY,

    output logic AW_READY,
    output logic W_READY,
    output logic [ID_W-1:0] B_ID,
    output resp_type B_RESP,
    output logic B_VALID,
    output logic UART_TXD
);

    localparam int BAUD_CNT_W = $clog2(CLKS_PER_BIT);
    localparam logic [BAUD_CNT_W-1:0] LAST_BAUD_CNT = CLKS_PER_BIT - 1;

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    logic write_fire;
    logic [9:0] frame; // Stop bit, data, start bit; bit 0 drives the pin
    logic [3:0] bit_cnt;
    logic [BAUD_CNT_W-1:0] baud_cnt;

    //=============================================================
    //                     AXI4 Write Channels
    //=============================================================
    // Address and data are accepted together, so one byte is one handshake.
    assign write_fire = AW_VALID && W_VALID && !B_VALID && (bit_cnt == 4'd0);
    assign AW_READY = write_fire;
    assign W_READY = write_fire;

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if(!ARESETn) begin
            B_VALID <= 1'b0;
            B_ID <= '0;
            B_RESP <= AXI_OKAY;
        end
        else if(write_fire) begin
            B_VALID <= 1'b1;
            B_ID <= AW_ID;
            B_RESP <= (W_STRB)? AXI_OKAY : AXI_SLVERR;
        end
        else if(B_READY) B_VALID <= 1'b0;
    end

    //=============================================================
    //                         Transmitter
    //=============================================================
    assign UART_TXD = frame[0];

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if(!ARESETn) begin
            frame <= '1;
            bit_cnt <= 4'd0;
            baud_cnt <= '0;
        end
        else if(write_fire && W_STRB) begin
            frame <= {1'b1, W_DATA, 1'b0};
            bit_cnt <= 4'd10;
            baud_cnt <= LAST_BAUD_CNT;
        end
        else if(bit_cnt != 4'd0) begin
            if(baud_cnt == '0) begin
                frame <= {1'b1, frame[9:1]};
                bit_cnt <= bit_cnt - 4'd1;
                baud_cnt <= LAST_BAUD_CNT;
            end
            else baud_cnt <= baud_cnt - 1'b1;
        end
    end

endmodule
