/******************************************************************************
* Copyright (C) 2027 Marco
*
* File Name:    ZCU104_TOP_tb.sv
* Project:      Five-Stage Pipelined RISC-V CPU
* Module:       ZCU104_TOP_tb
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

// Runs the board top from its two clock pins and decodes the UART pin.
//
// Plusargs:
//   +STOP=<text>   end the simulation when a received line starts with this
//   +MAX_US=<n>    give up after this many microseconds
//
// Defines:
//   GATE           the DUT is a netlist, so its baud rate cannot be changed
module ZCU104_TOP_tb #(
    parameter int BAUD_RATE = 115200
);

    localparam real BIT_NS = 1.0e9 / BAUD_RATE;

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    logic CLK_125_P;
    logic CLK_125_N;
    logic CPU_RESET;
    logic UART_TXD;
    logic [1:0] LED;

    logic [7:0] received;
    string line;
    string stop_text;
    int max_us;

    //=============================================================
    //                             DUT
    //=============================================================
    `ifdef GATE
        ZCU104_TOP u_dut (
            .CLK_125_P(CLK_125_P),
            .CLK_125_N(CLK_125_N),
            .CPU_RESET(CPU_RESET),
            .UART_TXD(UART_TXD),
            .LED(LED)
        );
    `else
        ZCU104_TOP #(
            .BAUD_RATE(BAUD_RATE)
        ) u_dut (
            .CLK_125_P(CLK_125_P),
            .CLK_125_N(CLK_125_N),
            .CPU_RESET(CPU_RESET),
            .UART_TXD(UART_TXD),
            .LED(LED)
        );
    `endif

    //=============================================================
    //                        Clock & Reset
    //=============================================================
    initial CLK_125_P = 1'b0;
    always #4 CLK_125_P = ~CLK_125_P;
    assign CLK_125_N = ~CLK_125_P;

    initial begin
        CPU_RESET = 1'b1;
        #1000 CPU_RESET = 1'b0;
    end

    //=============================================================
    //                        UART Receiver
    //=============================================================
    // Samples in the middle of each bit, like the USB bridge on the board.
    initial begin : UART_RECEIVER
        if(!$value$plusargs("STOP=%s", stop_text)) stop_text = "PASS";
        line = "";
        wait(LED[0] === 1'b1);
        forever begin
            @(negedge UART_TXD);
            #(BIT_NS / 2.0);
            if(UART_TXD !== 1'b0) $fatal(1, "[ERROR]: start bit is too short");
            for(int i = 0; i < 8; i++) begin
                #(BIT_NS);
                received[i] = UART_TXD;
            end
            #(BIT_NS);
            if((UART_TXD !== 1'b1) || $isunknown(received)) $fatal(1, "[ERROR]: broken UART frame");

            if(received == 8'h0A) begin
                $display("[UART] %s", line);
                if(line == "FAIL") $fatal(1, "[ERROR]: the program reports a failure");
                if(line == stop_text) finish_test();
                line = "";
            end
            else if(received != 8'h0D) begin
                line = {line, string'(received)};
                // The netlist is slow, so a prefix of a line can end the test.
                if((stop_text != "PASS") && (line == stop_text)) finish_test();
            end
        end
    end

    task automatic finish_test();
        $display("[RESULT] PASS time=%0t", $time);
        $finish;
    endtask

    initial begin : WATCHDOG
        if(!$value$plusargs("MAX_US=%d", max_us)) max_us = 40000;
        repeat(max_us) #1000;
        $display("[RESULT] TIMEOUT received \"%s\"", line);
        $finish;
    end

endmodule
