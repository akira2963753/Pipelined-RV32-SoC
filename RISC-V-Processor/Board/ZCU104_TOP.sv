/******************************************************************************
* Copyright (C) 2027 Marco
*
* File Name:    ZCU104_TOP.sv
* Project:      Five-Stage Pipelined RISC-V CPU
* Module:       ZCU104_TOP
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

module ZCU104_TOP #(
    parameter MEM_INIT_FILE = "program",
    parameter int BAUD_RATE = 115200
) (
    input CLK_125_P,
    input CLK_125_N,
    input CPU_RESET, // Push button, active high

    output logic UART_TXD,
    output logic [1:0] LED
);

    localparam int CORE_CLK_HZ = 250_000_000;

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    logic clk_125;
    logic clk_core_mmcm;
    logic clk_core;
    logic clk_feedback;
    logic mmcm_locked;
    logic core_rst_n;
    logic [26:0] heartbeat_cnt;

    //=============================================================
    //                        Clock & Reset
    //=============================================================
    IBUFDS u_clk_ibuf (
        .I(CLK_125_P),
        .IB(CLK_125_N),
        .O(clk_125)
    );

    // 125 MHz * 8 = 1000 MHz VCO, divided by 4 = 250 MHz.
    MMCME4_BASE #(
        .CLKIN1_PERIOD(8.000),
        .CLKFBOUT_MULT_F(8.000),
        .DIVCLK_DIVIDE(1),
        .CLKOUT0_DIVIDE_F(4.000)
    ) u_mmcm (
        .CLKIN1(clk_125),
        .CLKFBIN(clk_feedback),
        .CLKFBOUT(clk_feedback),
        .CLKFBOUTB(),
        .CLKOUT0(clk_core_mmcm),
        .CLKOUT0B(),
        .CLKOUT1(),
        .CLKOUT1B(),
        .CLKOUT2(),
        .CLKOUT2B(),
        .CLKOUT3(),
        .CLKOUT3B(),
        .CLKOUT4(),
        .CLKOUT5(),
        .CLKOUT6(),
        .LOCKED(mmcm_locked),
        .PWRDWN(1'b0),
        .RST(CPU_RESET)
    );

    BUFG u_clk_bufg (
        .I(clk_core_mmcm),
        .O(clk_core)
    );

    // RISCV_PROCESSOR synchronizes the release of this reset.
    assign core_rst_n = mmcm_locked && !CPU_RESET;

    //=============================================================
    //                          Processor
    //=============================================================
    RISCV_PROCESSOR #(
        .MEM_INIT_FILE(MEM_INIT_FILE),
        .UART_CLKS_PER_BIT(CORE_CLK_HZ / BAUD_RATE)
    ) u_processor (
        .ACLK(clk_core),
        .ARESETn(core_rst_n),
        .PC_OUT(),
        .UART_TXD(UART_TXD)
    );

    //=============================================================
    //                         Status LEDs
    //=============================================================
    always_ff @(posedge clk_core or negedge core_rst_n) begin
        if(!core_rst_n) heartbeat_cnt <= '0;
        else heartbeat_cnt <= heartbeat_cnt + 27'd1;
    end

    assign LED = {heartbeat_cnt[26], mmcm_locked};

endmodule
