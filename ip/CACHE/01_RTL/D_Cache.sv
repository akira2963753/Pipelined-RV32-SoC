/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    D_Cache.sv
* Project:      RISC-V CPU Cache
* Module:       D_Cache
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

import AXI4_PKG::*;

// Stores below POSTED_BYTES must never fail. They are complete as soon as the
// request is accepted, which CPU_REQ_POSTED reports, and get no response. All
// other stores wait for the AXI4 response, so their error is still precise.
module D_Cache #(
    parameter int DATA_W = 32,
    parameter int ADDR_W = 32,
    parameter int ID_W = 4,
    parameter int SET = 64,
    parameter int BLOCK_WORD_SIZE = 8,
    parameter int STORE_DEPTH = 8,
    parameter logic [ADDR_W:0] POSTED_BYTES = '0
) (
    input logic ACLK,
    input logic ARESETn,

    input logic CPU_REQ_VALID,
    output logic CPU_REQ_READY,
    output logic CPU_REQ_POSTED,
    input logic [ADDR_W-1:0] CPU_REQ_ADDR,
    input logic CPU_REQ_WRITE,
    input logic [DATA_W-1:0] CPU_REQ_WDATA,
    input logic [DATA_W/8-1:0] CPU_REQ_WSTRB,
    output logic CPU_RSP_VALID,
    input logic CPU_RSP_READY,
    output logic [DATA_W-1:0] CPU_RSP_DATA,
    output logic CPU_RSP_ERROR,
    output logic WRITE_IDLE, // Every accepted store has reached memory

    input logic INVALIDATE_VALID,
    output logic INVALIDATE_READY,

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
    input logic AW_READY,

    output logic [DATA_W-1:0] W_DATA,
    output logic [DATA_W/8-1:0] W_STRB,
    output logic W_LAST,
    output logic W_VALID,
    input logic W_READY,

    input logic [ID_W-1:0] B_ID,
    input resp_type B_RESP,
    input logic B_VALID,
    output logic B_READY,

    output logic [ID_W-1:0] AR_ID,
    output logic [ADDR_W-1:0] AR_ADDR,
    output logic [7:0] AR_LEN,
    output logic [2:0] AR_SIZE,
    output logic [1:0] AR_BURST,
    output logic AR_LOCK,
    output logic [3:0] AR_CACHE,
    output logic [2:0] AR_PROT,
    output logic [3:0] AR_QOS,
    output logic AR_VALID,
    input logic AR_READY,

    input logic [ID_W-1:0] R_ID,
    input logic [DATA_W-1:0] R_DATA,
    input resp_type R_RESP,
    input logic R_LAST,
    input logic R_VALID,
    output logic R_READY
);

    localparam int WAY_COUNT = 2;
    localparam int STRB_W = DATA_W / 8;
    localparam int BYTE_LSB = $clog2(STRB_W);
    localparam int WORD_OFFSET_W = $clog2(BLOCK_WORD_SIZE);
    localparam int INDEX_W = $clog2(SET);
    localparam int OFFSET_W = BYTE_LSB + WORD_OFFSET_W;
    localparam int TAG_W = ADDR_W - INDEX_W - OFFSET_W;
    localparam int REFILL_CNT_W = $clog2(BLOCK_WORD_SIZE);
    localparam int CACHE_WORDS = SET * BLOCK_WORD_SIZE;
    localparam int CACHE_WORD_ADDR_W = $clog2(CACHE_WORDS);
    localparam logic [REFILL_CNT_W-1:0] LAST_BEAT = BLOCK_WORD_SIZE - 1;

    typedef enum logic [1:0] {
        IDLE,
        STORE_WAIT,
        SEND_AR,
        REFILL
    } state_t;

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    state_t state;

    // Cache arrays
    logic [TAG_W-1:0] tag_way0 [0:SET-1];
    logic [TAG_W-1:0] tag_way1 [0:SET-1];
    logic valid_array [0:WAY_COUNT-1][0:SET-1];
    logic lru_array [0:SET-1];
    logic [WAY_COUNT-1:0] array_write;
    logic [STRB_W-1:0] array_write_strb;
    logic [CACHE_WORD_ADDR_W-1:0] array_write_addr;
    logic [DATA_W-1:0] array_write_data;

    // Request lookup
    logic [INDEX_W-1:0] request_index;
    logic [TAG_W-1:0] request_tag;
    logic [WORD_OFFSET_W-1:0] request_word;
    logic [CACHE_WORD_ADDR_W-1:0] request_data_addr;
    logic [DATA_W-1:0] request_data_way0;
    logic [DATA_W-1:0] request_data_way1;
    logic request_hit;
    logic request_hit_way;
    logic request_posted;
    logic request_fire;
    logic load_fire;
    logic store_fire;
    logic invalidate_fire;
    logic victim_way;

    // Response
    logic response_valid;
    logic [DATA_W-1:0] response_data;
    logic response_error;
    logic response_slot_ready;

    // Accepted store
    logic store_valid;
    logic store_posted;
    logic [ADDR_W-1:0] store_addr;
    logic [DATA_W-1:0] store_data;
    logic [STRB_W-1:0] store_strb;
    logic store_hit;
    logic store_hit_way;
    logic [CACHE_WORD_ADDR_W-1:0] store_data_addr;
    logic store_commit;
    logic store_overlap;

    // Store buffer
    logic buffer_space;
    logic buffer_empty;
    logic buffer_match;
    logic buffer_done;
    logic buffer_error;

    // Refill
    logic [ADDR_W-1:0] miss_line_addr;
    logic [INDEX_W-1:0] miss_index;
    logic [TAG_W-1:0] miss_tag;
    logic [WORD_OFFSET_W-1:0] miss_word;
    logic refill_way;
    logic [REFILL_CNT_W-1:0] refill_count;
    logic refill_failed;
    logic [DATA_W-1:0] refill_response_data;
    logic ar_fire;
    logic r_fire;
    logic current_beat_good;
    logic current_last_good;
    logic refill_commit;

    //=============================================================
    //                        Request Lookup
    //=============================================================
    assign request_index = CPU_REQ_ADDR[OFFSET_W+INDEX_W-1:OFFSET_W];
    assign request_tag = CPU_REQ_ADDR[ADDR_W-1:OFFSET_W+INDEX_W];
    assign request_word = CPU_REQ_ADDR[OFFSET_W-1:BYTE_LSB];
    assign request_data_addr = {request_index, request_word};
    assign request_posted = CPU_REQ_WRITE && ({1'b0, CPU_REQ_ADDR} < POSTED_BYTES);
    assign victim_way = (!valid_array[0][request_index])? 1'b0 :
                        (!valid_array[1][request_index])? 1'b1 : lru_array[request_index];

    always_comb begin : HIT_LOOKUP
        request_hit = 1'b0;
        request_hit_way = 1'b0;

        if(valid_array[0][request_index] && (tag_way0[request_index] == request_tag)) begin
            request_hit = 1'b1;
            request_hit_way = 1'b0;
        end
        else if(valid_array[1][request_index] && (tag_way1[request_index] == request_tag)) begin
            request_hit = 1'b1;
            request_hit_way = 1'b1;
        end
    end

    //=============================================================
    //                    CPU Ready-Valid Interface
    //=============================================================
    assign response_slot_ready = !response_valid || CPU_RSP_READY;

    // The store in front writes the arrays in this cycle, so a load of the same
    // word has to wait for the next one.
    assign store_overlap = store_valid && store_hit && (store_data_addr == request_data_addr);

    always_comb begin
        CPU_REQ_READY = (state == IDLE) && !INVALIDATE_VALID && response_slot_ready;
        if(request_posted) CPU_REQ_READY = CPU_REQ_READY && buffer_space;
        else if(CPU_REQ_WRITE) CPU_REQ_READY = CPU_REQ_READY && WRITE_IDLE;
        else CPU_REQ_READY = CPU_REQ_READY && !store_overlap;
    end

    assign request_fire = CPU_REQ_VALID && CPU_REQ_READY;
    assign load_fire = request_fire && !CPU_REQ_WRITE;
    assign store_fire = request_fire && CPU_REQ_WRITE;
    assign CPU_REQ_POSTED = request_fire && request_posted;

    assign CPU_RSP_VALID = response_valid;
    assign CPU_RSP_DATA = response_data;
    assign CPU_RSP_ERROR = response_error;

    assign WRITE_IDLE = !store_valid && buffer_empty;
    assign INVALIDATE_READY = (state == IDLE) && !response_valid && WRITE_IDLE;
    assign invalidate_fire = INVALIDATE_VALID && INVALIDATE_READY;

    //=============================================================
    //                         Store Buffer
    //=============================================================
    Store_Buffer #(
        .DATA_W(DATA_W),
        .ADDR_W(ADDR_W),
        .ID_W(ID_W),
        .DEPTH(STORE_DEPTH),
        .INDEX_LSB(OFFSET_W),
        .INDEX_W(INDEX_W)
    ) u_store_buffer (
        .ACLK(ACLK),
        .ARESETn(ARESETn),
        .PUSH_VALID(store_valid),
        .PUSH_ADDR(store_addr),
        .PUSH_DATA(store_data),
        .PUSH_STRB(store_strb),
        .CHECK_INDEX(miss_index),
        .SPACE(buffer_space),
        .EMPTY(buffer_empty),
        .INDEX_MATCH(buffer_match),
        .DONE(buffer_done),
        .ERROR(buffer_error),
        .AW_ID(AW_ID),
        .AW_ADDR(AW_ADDR),
        .AW_LEN(AW_LEN),
        .AW_SIZE(AW_SIZE),
        .AW_BURST(AW_BURST),
        .AW_LOCK(AW_LOCK),
        .AW_CACHE(AW_CACHE),
        .AW_PROT(AW_PROT),
        .AW_QOS(AW_QOS),
        .AW_VALID(AW_VALID),
        .AW_READY(AW_READY),
        .W_DATA(W_DATA),
        .W_STRB(W_STRB),
        .W_LAST(W_LAST),
        .W_VALID(W_VALID),
        .W_READY(W_READY),
        .B_ID(B_ID),
        .B_RESP(B_RESP),
        .B_VALID(B_VALID),
        .B_READY(B_READY)
    );

    //=============================================================
    //                      AXI4 Read Channels
    //=============================================================
    assign AR_ID = '0;
    assign AR_ADDR = miss_line_addr;
    assign AR_LEN = BLOCK_WORD_SIZE - 1;
    assign AR_SIZE = BYTE_LSB;
    assign AR_BURST = 2'b01;
    assign AR_LOCK = 1'b0;
    assign AR_CACHE = 4'b0000;
    assign AR_PROT = 3'b000;
    assign AR_QOS = 4'b0000;
    // No store is accepted during a miss, so this stays high until AR_READY.
    assign AR_VALID = (state == SEND_AR) && !buffer_match;
    assign R_READY = (state == REFILL);

    assign ar_fire = AR_VALID && AR_READY;
    assign r_fire = R_VALID && R_READY;
    assign current_beat_good = (R_ID == AR_ID) && (R_RESP == AXI_OKAY);
    assign current_last_good = R_LAST == (refill_count == LAST_BEAT);
    assign refill_commit = r_fire && R_LAST && !refill_failed &&
                           current_beat_good && current_last_good;

    //=============================================================
    //                         Cache Arrays
    //=============================================================
    assign store_commit = store_hit && ((store_posted)? store_valid :
                          ((state == STORE_WAIT) && buffer_done && !buffer_error));

    always_comb begin
        array_write = '0;
        array_write_strb = store_strb;
        array_write_addr = store_data_addr;
        array_write_data = store_data;
        if(state == REFILL) begin
            array_write[refill_way] = r_fire && current_beat_good;
            array_write_strb = '1;
            array_write_addr = {miss_index, refill_count};
            array_write_data = R_DATA;
        end
        else array_write[store_hit_way] = store_commit;
    end

    // One array per byte, and no reset, so that they map to distributed RAM.
    generate
        for(genvar b = 0; b < STRB_W; b++) begin : BYTE_LANE
            logic [7:0] data_way0 [0:CACHE_WORDS-1];
            logic [7:0] data_way1 [0:CACHE_WORDS-1];

            always_ff @(posedge ACLK) begin
                if(array_write[0] && array_write_strb[b]) data_way0[array_write_addr] <= array_write_data[b*8 +: 8];
                if(array_write[1] && array_write_strb[b]) data_way1[array_write_addr] <= array_write_data[b*8 +: 8];
            end

            assign request_data_way0[b*8 +: 8] = data_way0[request_data_addr];
            assign request_data_way1[b*8 +: 8] = data_way1[request_data_addr];
        end
    endgenerate

    always_ff @(posedge ACLK) begin : TAG_ARRAYS
        if(refill_commit && !refill_way) tag_way0[miss_index] <= miss_tag;
        if(refill_commit && refill_way) tag_way1[miss_index] <= miss_tag;
    end

    //=============================================================
    //                         Cache Control
    //=============================================================
    always_ff @(posedge ACLK or negedge ARESETn) begin : CACHE_CONTROL
        if(!ARESETn) begin
            state <= IDLE;
            response_valid <= 1'b0;
            response_data <= '0;
            response_error <= 1'b0;
            store_valid <= 1'b0;
            store_posted <= 1'b0;
            store_addr <= '0;
            store_data <= '0;
            store_strb <= '0;
            store_hit <= 1'b0;
            store_hit_way <= 1'b0;
            store_data_addr <= '0;
            miss_line_addr <= '0;
            miss_index <= '0;
            miss_tag <= '0;
            miss_word <= '0;
            refill_way <= 1'b0;
            refill_count <= '0;
            refill_failed <= 1'b0;
            refill_response_data <= '0;

            for(int set_idx = 0; set_idx < SET; set_idx++) begin
                valid_array[0][set_idx] <= 1'b0;
                valid_array[1][set_idx] <= 1'b0;
                lru_array[set_idx] <= 1'b0;
            end
        end
        else begin
            if(response_valid && CPU_RSP_READY) response_valid <= 1'b0;

            store_valid <= store_fire;
            if(store_fire) begin
                store_posted <= request_posted;
                store_addr <= CPU_REQ_ADDR;
                store_data <= CPU_REQ_WDATA;
                store_strb <= CPU_REQ_WSTRB;
                store_hit <= request_hit;
                store_hit_way <= request_hit_way;
                store_data_addr <= request_data_addr;
            end

            if(store_commit) lru_array[store_data_addr[WORD_OFFSET_W +: INDEX_W]] <= ~store_hit_way;

            case(state)
                IDLE: begin
                    if(invalidate_fire) begin
                        for(int set_idx = 0; set_idx < SET; set_idx++) begin
                            valid_array[0][set_idx] <= 1'b0;
                            valid_array[1][set_idx] <= 1'b0;
                            lru_array[set_idx] <= 1'b0;
                        end
                    end

                    if(store_fire && !request_posted) state <= STORE_WAIT;

                    if(load_fire) begin
                        response_data <= (request_hit_way)? request_data_way1 : request_data_way0;
                        response_error <= 1'b0;
                        miss_line_addr <= {
                            CPU_REQ_ADDR[ADDR_W-1:OFFSET_W],
                            {OFFSET_W{1'b0}}
                        };
                        miss_index <= request_index;
                        miss_tag <= request_tag;
                        miss_word <= request_word;
                        refill_way <= victim_way;
                        refill_count <= '0;
                        refill_failed <= 1'b0;

                        if(request_hit) begin
                            response_valid <= 1'b1;
                            lru_array[request_index] <= ~request_hit_way;
                        end
                        else begin
                            // A failed refill leaves partial data behind, so the old line must already be gone.
                            valid_array[victim_way][request_index] <= 1'b0;
                            state <= SEND_AR;
                        end
                    end
                end

                STORE_WAIT: begin
                    if(buffer_done) begin
                        response_valid <= 1'b1;
                        response_data <= '0;
                        response_error <= buffer_error;
                        state <= IDLE;
                    end
                end

                SEND_AR: begin
                    if(ar_fire) state <= REFILL;
                end

                REFILL: begin
                    if(r_fire) begin
                        if(current_beat_good && (refill_count == miss_word)) refill_response_data <= R_DATA;

                        if(!current_beat_good || !current_last_good) refill_failed <= 1'b1;

                        if(R_LAST) begin
                            response_valid <= 1'b1;
                            state <= IDLE;

                            if(refill_commit) begin
                                response_error <= 1'b0;
                                response_data <= (refill_count == miss_word)?
                                                 R_DATA : refill_response_data;
                                lru_array[miss_index] <= ~refill_way;

                                valid_array[refill_way][miss_index] <= 1'b1;
                            end
                            else begin
                                response_error <= 1'b1;
                                response_data <= '0;
                            end
                        end
                        else refill_count <= refill_count + 1'b1;
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
