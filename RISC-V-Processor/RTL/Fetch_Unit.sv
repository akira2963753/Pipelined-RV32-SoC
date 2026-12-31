/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    Fetch_Unit.sv
* Project:      Five-Stage Pipelined RISC-V CPU
* Module:       Fetch_Unit
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

import CPU_PKG::*;

module Fetch_Unit #(
    parameter logic [31:0] RESET_VECTOR = 32'h0000_0000
) (
    input clk,
    input rst_n,
    input redirect,
    input [31:0] redirect_pc,
    input hold,
    input decode_ready,
    input [31:0] predict_pc,
    input cache_req_ready,
    input cache_rsp_valid,
    input [31:0] cache_rsp_data,
    input cache_rsp_error,

    output logic cache_req_valid,
    output logic [31:0] fetch_pc,
    output logic cache_rsp_ready,
    output if_id_t fetch_packet
);

    // The I-Cache holds at most two requests (lookup and response), so four
    // entries never limit throughput and full only acts as a safety guard.
    localparam int QUEUE_DEPTH = 4;
    localparam int PTR_W = $clog2(QUEUE_DEPTH);

    logic [31:0] queue_pc [0:QUEUE_DEPTH-1];
    logic [31:0] queue_predict_pc [0:QUEUE_DEPTH-1];
    logic queue_kill [0:QUEUE_DEPTH-1];
    logic [PTR_W:0] write_ptr;
    logic [PTR_W:0] read_ptr;
    logic queue_full;
    logic head_kill;
    logic req_fire;
    logic rsp_fire;

    //=============================================================
    //                       I-Cache Request
    //=============================================================
    assign queue_full = (write_ptr[PTR_W] != read_ptr[PTR_W]) &&
                        (write_ptr[PTR_W-1:0] == read_ptr[PTR_W-1:0]);
    assign cache_req_valid = !queue_full && !hold;
    assign req_fire = cache_req_valid && cache_req_ready;

    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) fetch_pc <= RESET_VECTOR;
        else if(redirect) fetch_pc <= redirect_pc;
        else if(req_fire) fetch_pc <= predict_pc;
    end

    //=============================================================
    //                   In-Flight Request Queue
    //=============================================================
    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            write_ptr <= '0;
            read_ptr <= '0;
            for(int i = 0; i < QUEUE_DEPTH; i++) begin
                queue_pc[i] <= '0;
                queue_predict_pc[i] <= '0;
                queue_kill[i] <= 1'b0;
            end
        end
        else begin
            if(req_fire) begin
                queue_pc[write_ptr[PTR_W-1:0]] <= fetch_pc;
                queue_predict_pc[write_ptr[PTR_W-1:0]] <= predict_pc;
                queue_kill[write_ptr[PTR_W-1:0]] <= 1'b0;
                write_ptr <= write_ptr + 1'b1;
            end

            if(rsp_fire) read_ptr <= read_ptr + 1'b1;

            // Also covers a request accepted in the redirect cycle itself.
            if(redirect || hold) begin
                for(int i = 0; i < QUEUE_DEPTH; i++) queue_kill[i] <= 1'b1;
            end
        end
    end

    //=============================================================
    //                      I-Cache Response
    //=============================================================
    // Redirect is not needed here: IF_ID is flushed in the same cycle, and a
    // response that stays pending finds its kill bit set in the next one.
    assign head_kill = queue_kill[read_ptr[PTR_W-1:0]] || hold;
    assign cache_rsp_ready = head_kill || decode_ready;
    assign rsp_fire = cache_rsp_valid && cache_rsp_ready;

    assign fetch_packet.valid = cache_rsp_valid && !head_kill;
    assign fetch_packet.pc = queue_pc[read_ptr[PTR_W-1:0]];
    assign fetch_packet.predict_pc = queue_predict_pc[read_ptr[PTR_W-1:0]];
    assign fetch_packet.instr = cache_rsp_data;
    assign fetch_packet.fetch_error = cache_rsp_error;

endmodule
