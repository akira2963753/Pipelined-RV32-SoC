/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    Store_Buffer.sv
* Project:      RISC-V CPU Cache
* Module:       Store_Buffer
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

import AXI4_PKG::*;

// Queue of stores that still have to reach memory. They leave in program order,
// one AXI4 write at a time.
module Store_Buffer #(
    parameter int DATA_W = 32,
    parameter int ADDR_W = 32,
    parameter int ID_W = 4,
    parameter int DEPTH = 8,
    parameter int INDEX_LSB = 5,
    parameter int INDEX_W = 6
) (
    input ACLK,
    input ARESETn,
    input PUSH_VALID,
    input [ADDR_W-1:0] PUSH_ADDR,
    input [DATA_W-1:0] PUSH_DATA,
    input [DATA_W/8-1:0] PUSH_STRB,
    input [INDEX_W-1:0] CHECK_INDEX,

    output logic SPACE, // Room for two stores: one is in the D-Cache register
    output logic EMPTY,
    output logic INDEX_MATCH,
    output logic DONE,
    output logic ERROR,

    output logic [ID_W-1:0] AW_ID,
    output logic [ADDR_W-1:0] AW_ADDR,
    output logic [7:0] AW_LEN,
    output logic [2:0] AW_SIZE,
    output logic [1:0] AW_BURST,
    output logic AW_LOCK,
    output logic [3:0] AW_CACHE,
    output logic [2:0] AW_PROT,
    output logic [3:0] AW_QOS,
    output logic AW_VALID,
    input AW_READY,

    output logic [DATA_W-1:0] W_DATA,
    output logic [DATA_W/8-1:0] W_STRB,
    output logic W_LAST,
    output logic W_VALID,
    input W_READY,

    input [ID_W-1:0] B_ID,
    input resp_type B_RESP,
    input B_VALID,
    output logic B_READY
);

    localparam int STRB_W = DATA_W / 8;
    localparam int BYTE_LSB = $clog2(STRB_W);
    localparam int WORD_ADDR_W = ADDR_W - BYTE_LSB;
    localparam int PTR_W = $clog2(DEPTH);
    localparam int ENTRY_W = WORD_ADDR_W + DATA_W + STRB_W;

    typedef enum logic [1:0] {IDLE, SEND_AW_W, WAIT_B} state_t;

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    // Queue
    logic [ENTRY_W-1:0] entry [0:DEPTH-1];
    logic [INDEX_W-1:0] entry_index [0:DEPTH-1];
    logic [DEPTH-1:0] entry_valid;
    logic [PTR_W-1:0] write_ptr;
    logic [PTR_W-1:0] read_ptr;
    logic [PTR_W:0] count;
    logic pop;

    // AXI4 write
    state_t state;
    logic [WORD_ADDR_W-1:0] write_word_addr;
    logic [DATA_W-1:0] write_data;
    logic [STRB_W-1:0] write_strb;
    logic aw_done;
    logic w_done;
    logic aw_fire;
    logic w_fire;

    //=============================================================
    //                            Queue
    //=============================================================
    assign pop = (count != '0) && ((state == IDLE) || DONE);
    assign SPACE = (count <= DEPTH - 2);
    assign EMPTY = (count == '0) && (state == IDLE);

    // Kept out of the reset block so that the entries map to distributed RAM.
    always_ff @(posedge ACLK) begin
        if(PUSH_VALID) entry[write_ptr] <= {PUSH_ADDR[ADDR_W-1:BYTE_LSB], PUSH_DATA, PUSH_STRB};
    end

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if(!ARESETn) begin
            entry_valid <= '0;
            write_ptr <= '0;
            read_ptr <= '0;
            count <= '0;
            for(int i = 0; i < DEPTH; i++) entry_index[i] <= '0;
        end
        else begin
            if(pop) begin
                entry_valid[read_ptr] <= 1'b0;
                read_ptr <= read_ptr + 1'b1;
            end

            if(PUSH_VALID) begin
                entry_valid[write_ptr] <= 1'b1;
                entry_index[write_ptr] <= PUSH_ADDR[INDEX_LSB +: INDEX_W];
                write_ptr <= write_ptr + 1'b1;
            end

            if(PUSH_VALID && !pop) count <= count + 1'b1;
            else if(!PUSH_VALID && pop) count <= count - 1'b1;
        end
    end

    // A refill may pass stores to other sets. Comparing only the set index is
    // enough, because the same line always has the same index.
    always_comb begin
        INDEX_MATCH = (state != IDLE) && (AW_ADDR[INDEX_LSB +: INDEX_W] == CHECK_INDEX);
        for(int i = 0; i < DEPTH; i++) begin
            if(entry_valid[i] && (entry_index[i] == CHECK_INDEX)) INDEX_MATCH = 1'b1;
        end
    end

    //=============================================================
    //                     AXI4 Write Channels
    //=============================================================
    assign AW_ID = '0;
    assign AW_ADDR = {write_word_addr, {BYTE_LSB{1'b0}}};
    assign AW_LEN = 8'd0;
    assign AW_SIZE = BYTE_LSB;
    assign AW_BURST = 2'b01;
    assign AW_LOCK = 1'b0;
    assign AW_CACHE = 4'b0000;
    assign AW_PROT = 3'b000;
    assign AW_QOS = 4'b0000;
    assign AW_VALID = (state == SEND_AW_W) && !aw_done;

    assign W_DATA = write_data;
    assign W_STRB = write_strb;
    assign W_LAST = 1'b1;
    assign W_VALID = (state == SEND_AW_W) && !w_done;
    assign B_READY = (state == WAIT_B);

    assign aw_fire = AW_VALID && AW_READY;
    assign w_fire = W_VALID && W_READY;
    assign DONE = B_VALID && B_READY;
    assign ERROR = (B_ID != AW_ID) || (B_RESP != AXI_OKAY);

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if(!ARESETn) begin
            state <= IDLE;
            write_word_addr <= '0;
            write_data <= '0;
            write_strb <= '0;
            aw_done <= 1'b0;
            w_done <= 1'b0;
        end
        else if(pop) begin
            {write_word_addr, write_data, write_strb} <= entry[read_ptr];
            aw_done <= 1'b0;
            w_done <= 1'b0;
            state <= SEND_AW_W;
        end
        else begin
            case(state)
                SEND_AW_W: begin
                    if(aw_fire) aw_done <= 1'b1;
                    if(w_fire) w_done <= 1'b1;
                    if((aw_done || aw_fire) && (w_done || w_fire)) state <= WAIT_B;
                end
                WAIT_B: if(DONE) state <= IDLE;
                default: state <= IDLE;
            endcase
        end
    end

endmodule
