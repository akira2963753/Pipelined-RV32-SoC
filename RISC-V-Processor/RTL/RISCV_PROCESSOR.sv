/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    RISCV_PROCESSOR.sv
* Project:      Five-Stage Pipelined RISC-V CPU
* Module:       RISCV_PROCESSOR
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

`include "SYSTEM_DEF.vh"

import AXI4_PKG::*;

module RISCV_PROCESSOR #(
    parameter int MEM_DEPTH = `BRAM_DEPTH,
    parameter MEM_INIT_FILE = "",
    parameter logic [31:0] RESET_VECTOR = 32'h0000_0000,
    parameter int UART_CLKS_PER_BIT = 2170 // 115200 baud at 250 MHz
) (
    input ACLK,
    input ARESETn,

    output logic [`PC_WIDTH-1:0] PC_OUT,
    output logic UART_TXD
);

    localparam int MEM_ADDR_W = $clog2(MEM_DEPTH);

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    // Reset synchronizer
    (* ASYNC_REG = "TRUE" *) logic [1:0] reset_sync;
    logic core_rst_n;

    // Instruction AXI4
    logic [`AXI_ID_W-1:0] I_AR_ID;
    logic [`ADDR_W-1:0] I_AR_ADDR;
    logic [7:0] I_AR_LEN;
    logic [2:0] I_AR_SIZE;
    logic [1:0] I_AR_BURST;
    logic I_AR_LOCK;
    logic [3:0] I_AR_CACHE;
    logic [2:0] I_AR_PROT;
    logic [3:0] I_AR_QOS;
    logic I_AR_VALID;
    logic I_AR_READY;
    logic [`AXI_ID_W-1:0] I_R_ID;
    logic [`DATA_W-1:0] I_R_DATA;
    resp_type I_R_RESP;
    logic I_R_LAST;
    logic I_R_VALID;
    logic I_R_READY;

    // Data AXI4
    logic [`AXI_ID_W-1:0] D_AW_ID;
    logic [`ADDR_W-1:0] D_AW_ADDR;
    logic [7:0] D_AW_LEN;
    logic [2:0] D_AW_SIZE;
    logic [1:0] D_AW_BURST;
    logic D_AW_LOCK;
    logic [3:0] D_AW_CACHE;
    logic [2:0] D_AW_PROT;
    logic [3:0] D_AW_QOS;
    logic D_AW_VALID;
    logic D_AW_READY;
    logic [`DATA_W-1:0] D_W_DATA;
    logic [`DATA_W/8-1:0] D_W_STRB;
    logic D_W_LAST;
    logic D_W_VALID;
    logic D_W_READY;
    logic [`AXI_ID_W-1:0] D_B_ID;
    resp_type D_B_RESP;
    logic D_B_VALID;
    logic D_B_READY;
    logic [`AXI_ID_W-1:0] D_AR_ID;
    logic [`ADDR_W-1:0] D_AR_ADDR;
    logic [7:0] D_AR_LEN;
    logic [2:0] D_AR_SIZE;
    logic [1:0] D_AR_BURST;
    logic D_AR_LOCK;
    logic [3:0] D_AR_CACHE;
    logic [2:0] D_AR_PROT;
    logic [3:0] D_AR_QOS;
    logic D_AR_VALID;
    logic D_AR_READY;
    logic [`AXI_ID_W-1:0] D_R_ID;
    logic [`DATA_W-1:0] D_R_DATA;
    resp_type D_R_RESP;
    logic D_R_LAST;
    logic D_R_VALID;
    logic D_R_READY;

    // Write channel routing: UART or memory
    logic uart_select;
    logic bus_aw_ready;
    logic bus_w_ready;
    logic [`AXI_ID_W-1:0] bus_b_id;
    resp_type bus_b_resp;
    logic bus_b_valid;
    logic uart_aw_ready;
    logic uart_w_ready;
    logic [`AXI_ID_W-1:0] uart_b_id;
    resp_type uart_b_resp;
    logic uart_b_valid;

    // Unified memory
    logic i_mem_en;
    logic [MEM_ADDR_W-1:0] i_mem_addr;
    logic [31:0] i_mem_rdata;
    logic d_mem_en;
    logic [3:0] d_mem_we;
    logic [MEM_ADDR_W-1:0] d_mem_addr;
    logic [31:0] d_mem_wdata;
    logic [31:0] d_mem_rdata;

    //=============================================================
    //                     Reset Synchronizer
    //=============================================================
    // Asserts asynchronously and releases on a clock edge, so every flop
    // leaves reset in the same cycle.
    always_ff @(posedge ACLK or negedge ARESETn) begin
        if(!ARESETn) reset_sync <= 2'b00;
        else reset_sync <= {reset_sync[0], 1'b1};
    end

    assign core_rst_n = reset_sync[1];

    //=============================================================
    //                       RISC-V CPU Core
    //=============================================================
    RISCV_CPU #(
        .RESET_VECTOR(RESET_VECTOR),
        .MEM_BYTES(MEM_DEPTH * 4)
    ) u_cpu (
        .ACLK(ACLK),
        .ARESETn(core_rst_n),
        .I_AR_ID(I_AR_ID),
        .I_AR_ADDR(I_AR_ADDR),
        .I_AR_LEN(I_AR_LEN),
        .I_AR_SIZE(I_AR_SIZE),
        .I_AR_BURST(I_AR_BURST),
        .I_AR_LOCK(I_AR_LOCK),
        .I_AR_CACHE(I_AR_CACHE),
        .I_AR_PROT(I_AR_PROT),
        .I_AR_QOS(I_AR_QOS),
        .I_AR_VALID(I_AR_VALID),
        .I_AR_READY(I_AR_READY),
        .I_R_ID(I_R_ID),
        .I_R_DATA(I_R_DATA),
        .I_R_RESP(I_R_RESP),
        .I_R_LAST(I_R_LAST),
        .I_R_VALID(I_R_VALID),
        .I_R_READY(I_R_READY),
        .D_AW_ID(D_AW_ID),
        .D_AW_ADDR(D_AW_ADDR),
        .D_AW_LEN(D_AW_LEN),
        .D_AW_SIZE(D_AW_SIZE),
        .D_AW_BURST(D_AW_BURST),
        .D_AW_LOCK(D_AW_LOCK),
        .D_AW_CACHE(D_AW_CACHE),
        .D_AW_PROT(D_AW_PROT),
        .D_AW_QOS(D_AW_QOS),
        .D_AW_VALID(D_AW_VALID),
        .D_AW_READY(D_AW_READY),
        .D_W_DATA(D_W_DATA),
        .D_W_STRB(D_W_STRB),
        .D_W_LAST(D_W_LAST),
        .D_W_VALID(D_W_VALID),
        .D_W_READY(D_W_READY),
        .D_B_ID(D_B_ID),
        .D_B_RESP(D_B_RESP),
        .D_B_VALID(D_B_VALID),
        .D_B_READY(D_B_READY),
        .D_AR_ID(D_AR_ID),
        .D_AR_ADDR(D_AR_ADDR),
        .D_AR_LEN(D_AR_LEN),
        .D_AR_SIZE(D_AR_SIZE),
        .D_AR_BURST(D_AR_BURST),
        .D_AR_LOCK(D_AR_LOCK),
        .D_AR_CACHE(D_AR_CACHE),
        .D_AR_PROT(D_AR_PROT),
        .D_AR_QOS(D_AR_QOS),
        .D_AR_VALID(D_AR_VALID),
        .D_AR_READY(D_AR_READY),
        .D_R_ID(D_R_ID),
        .D_R_DATA(D_R_DATA),
        .D_R_RESP(D_R_RESP),
        .D_R_LAST(D_R_LAST),
        .D_R_VALID(D_R_VALID),
        .D_R_READY(D_R_READY),
        .PC_OUT(PC_OUT)
    );

    //=============================================================
    //                    Instruction AXI4 Bus
    //=============================================================
    AXI4_Bus #(
        .DATA_W(`DATA_W),
        .ADDR_W(`ADDR_W),
        .ID_W(`AXI_ID_W),
        .BRAM_DEPTH(MEM_DEPTH)
    ) u_instruction_bus (
        .ACLK(ACLK),
        .ARESETn(core_rst_n),
        .AW_ID('0),
        .AW_ADDR('0),
        .AW_LEN('0),
        .AW_SIZE('0),
        .AW_BURST('0),
        .AW_LOCK(1'b0),
        .AW_CACHE('0),
        .AW_PROT('0),
        .AW_QOS('0),
        .AW_VALID(1'b0),
        .AW_READY(),
        .W_DATA('0),
        .W_STRB('0),
        .W_LAST(1'b0),
        .W_VALID(1'b0),
        .W_READY(),
        .B_ID(),
        .B_RESP(),
        .B_VALID(),
        .B_READY(1'b0),
        .AR_ID(I_AR_ID),
        .AR_ADDR(I_AR_ADDR),
        .AR_LEN(I_AR_LEN),
        .AR_SIZE(I_AR_SIZE),
        .AR_BURST(I_AR_BURST),
        .AR_LOCK(I_AR_LOCK),
        .AR_CACHE(I_AR_CACHE),
        .AR_PROT(I_AR_PROT),
        .AR_QOS(I_AR_QOS),
        .AR_VALID(I_AR_VALID),
        .AR_READY(I_AR_READY),
        .R_ID(I_R_ID),
        .R_DATA(I_R_DATA),
        .R_RESP(I_R_RESP),
        .R_LAST(I_R_LAST),
        .R_VALID(I_R_VALID),
        .R_READY(I_R_READY),
        .BRAM_EN(i_mem_en),
        .BRAM_WE(),
        .BRAM_ADDR(i_mem_addr),
        .BRAM_DIN(),
        .BRAM_DOUT(i_mem_rdata)
    );

    //=============================================================
    //                     Data Write Routing
    //=============================================================
    // The D-Cache has one write in flight and holds its address until the
    // response, so the address alone also routes W and B. Loads always go to the
    // memory bus, which answers the UART address with a decode error.
    assign uart_select = (D_AW_ADDR == `UART_ADDR);
    assign D_AW_READY = (uart_select)? uart_aw_ready : bus_aw_ready;
    assign D_W_READY = (uart_select)? uart_w_ready : bus_w_ready;
    assign D_B_ID = (uart_select)? uart_b_id : bus_b_id;
    assign D_B_RESP = (uart_select)? uart_b_resp : bus_b_resp;
    assign D_B_VALID = (uart_select)? uart_b_valid : bus_b_valid;

    AXI4_UART #(
        .CLKS_PER_BIT(UART_CLKS_PER_BIT),
        .ID_W(`AXI_ID_W)
    ) u_uart (
        .ACLK(ACLK),
        .ARESETn(core_rst_n),
        .AW_ID(D_AW_ID),
        .AW_VALID(D_AW_VALID && uart_select),
        .W_DATA(D_W_DATA[7:0]),
        .W_STRB(D_W_STRB[0]),
        .W_VALID(D_W_VALID && uart_select),
        .B_READY(D_B_READY && uart_select),
        .AW_READY(uart_aw_ready),
        .W_READY(uart_w_ready),
        .B_ID(uart_b_id),
        .B_RESP(uart_b_resp),
        .B_VALID(uart_b_valid),
        .UART_TXD(UART_TXD)
    );

    //=============================================================
    //                        Data AXI4 Bus
    //=============================================================
    AXI4_Bus #(
        .DATA_W(`DATA_W),
        .ADDR_W(`ADDR_W),
        .ID_W(`AXI_ID_W),
        .BRAM_DEPTH(MEM_DEPTH)
    ) u_data_bus (
        .ACLK(ACLK),
        .ARESETn(core_rst_n),
        .AW_ID(D_AW_ID),
        .AW_ADDR(D_AW_ADDR),
        .AW_LEN(D_AW_LEN),
        .AW_SIZE(D_AW_SIZE),
        .AW_BURST(D_AW_BURST),
        .AW_LOCK(D_AW_LOCK),
        .AW_CACHE(D_AW_CACHE),
        .AW_PROT(D_AW_PROT),
        .AW_QOS(D_AW_QOS),
        .AW_VALID(D_AW_VALID && !uart_select),
        .AW_READY(bus_aw_ready),
        .W_DATA(D_W_DATA),
        .W_STRB(D_W_STRB),
        .W_LAST(D_W_LAST),
        .W_VALID(D_W_VALID && !uart_select),
        .W_READY(bus_w_ready),
        .B_ID(bus_b_id),
        .B_RESP(bus_b_resp),
        .B_VALID(bus_b_valid),
        .B_READY(D_B_READY && !uart_select),
        .AR_ID(D_AR_ID),
        .AR_ADDR(D_AR_ADDR),
        .AR_LEN(D_AR_LEN),
        .AR_SIZE(D_AR_SIZE),
        .AR_BURST(D_AR_BURST),
        .AR_LOCK(D_AR_LOCK),
        .AR_CACHE(D_AR_CACHE),
        .AR_PROT(D_AR_PROT),
        .AR_QOS(D_AR_QOS),
        .AR_VALID(D_AR_VALID),
        .AR_READY(D_AR_READY),
        .R_ID(D_R_ID),
        .R_DATA(D_R_DATA),
        .R_RESP(D_R_RESP),
        .R_LAST(D_R_LAST),
        .R_VALID(D_R_VALID),
        .R_READY(D_R_READY),
        .BRAM_EN(d_mem_en),
        .BRAM_WE(d_mem_we),
        .BRAM_ADDR(d_mem_addr),
        .BRAM_DIN(d_mem_wdata),
        .BRAM_DOUT(d_mem_rdata)
    );

    //=============================================================
    //                       Unified Memory
    //=============================================================
    (* KEEP_HIERARCHY = "yes" *)
    Unified_BRAM #(
        .DEPTH(MEM_DEPTH),
        .INIT_FILE(MEM_INIT_FILE)
    ) u_memory (
        .clk(ACLK),
        .port_a_en(i_mem_en),
        .port_a_addr(i_mem_addr),
        .port_b_en(d_mem_en),
        .port_b_we(d_mem_we),
        .port_b_addr(d_mem_addr),
        .port_b_wdata(d_mem_wdata),
        .port_a_rdata(i_mem_rdata),
        .port_b_rdata(d_mem_rdata)
    );

endmodule
