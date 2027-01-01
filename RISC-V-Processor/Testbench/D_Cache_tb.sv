/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    D_Cache_tb.sv
* Project:      Five-Stage Pipelined RISC-V CPU
* Module:       D_Cache_tb
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

import AXI4_PKG::*;

// Random loads and stores against a memory with random delays. Reads and writes
// of the memory are independent, so a load that passes an older store to the
// same line returns old data and fails.
//
// Plusargs: +SEED=<dec> +REQUESTS=<dec>
module D_Cache_tb;

    localparam real CLK_PERIOD = 4.0;
    localparam int MEM_WORDS = 16384;
    localparam logic [32:0] POSTED_BYTES = 33'h4000; // Above: stores wait for the response
    localparam logic [31:0] ERROR_BASE = 32'h8000; // Above: every access fails

    typedef struct {
        logic [31:0] addr;
        logic [31:0] data;
        logic write;
        logic error;
    } response_t;

    typedef struct {
        logic [31:0] addr;
        logic [31:0] data;
        logic [3:0] strb;
    } store_t;

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    logic ACLK, ARESETn;

    // CPU side
    logic req_valid, req_ready, req_posted, req_write;
    logic [31:0] req_addr, req_wdata;
    logic [3:0] req_wstrb;
    logic rsp_valid, rsp_ready, rsp_error;
    logic [31:0] rsp_data;
    logic write_idle;
    logic invalidate_valid, invalidate_ready;

    // AXI4
    logic [31:0] aw_addr, w_data, ar_addr, r_data;
    logic [3:0] w_strb;
    logic aw_valid, aw_ready, w_valid, w_ready, b_valid, b_ready;
    logic ar_valid, ar_ready, r_valid, r_ready, r_last;
    resp_type b_resp, r_resp;

    // Memory and reference
    logic [31:0] memory [0:MEM_WORDS-1];
    logic [31:0] reference [0:MEM_WORDS-1];
    response_t expected_responses [$];
    store_t expected_stores [$];
    logic aw_seen, w_seen, read_active;
    logic [31:0] write_addr, write_data, read_addr;
    logic [3:0] write_strb;
    logic [2:0] read_beat;

    int seed, requests;
    int load_count, posted_count, waited_count, refill_count, overtake_count;
    int idle_percent, busy_percent;

    //=============================================================
    //                             DUT
    //=============================================================
    D_Cache #(
        .STORE_DEPTH(8),
        .POSTED_BYTES(POSTED_BYTES)
    ) u_dut (
        .ACLK(ACLK),
        .ARESETn(ARESETn),
        .CPU_REQ_VALID(req_valid),
        .CPU_REQ_READY(req_ready),
        .CPU_REQ_POSTED(req_posted),
        .CPU_REQ_ADDR(req_addr),
        .CPU_REQ_WRITE(req_write),
        .CPU_REQ_WDATA(req_wdata),
        .CPU_REQ_WSTRB(req_wstrb),
        .CPU_RSP_VALID(rsp_valid),
        .CPU_RSP_READY(rsp_ready),
        .CPU_RSP_DATA(rsp_data),
        .CPU_RSP_ERROR(rsp_error),
        .WRITE_IDLE(write_idle),
        .INVALIDATE_VALID(invalidate_valid),
        .INVALIDATE_READY(invalidate_ready),
        .AW_ID(),
        .AW_ADDR(aw_addr),
        .AW_LEN(),
        .AW_SIZE(),
        .AW_BURST(),
        .AW_LOCK(),
        .AW_CACHE(),
        .AW_PROT(),
        .AW_QOS(),
        .AW_VALID(aw_valid),
        .AW_READY(aw_ready),
        .W_DATA(w_data),
        .W_STRB(w_strb),
        .W_LAST(),
        .W_VALID(w_valid),
        .W_READY(w_ready),
        .B_ID('0),
        .B_RESP(b_resp),
        .B_VALID(b_valid),
        .B_READY(b_ready),
        .AR_ID(),
        .AR_ADDR(ar_addr),
        .AR_LEN(),
        .AR_SIZE(),
        .AR_BURST(),
        .AR_LOCK(),
        .AR_CACHE(),
        .AR_PROT(),
        .AR_QOS(),
        .AR_VALID(ar_valid),
        .AR_READY(ar_ready),
        .R_ID('0),
        .R_DATA(r_data),
        .R_RESP(r_resp),
        .R_LAST(r_last),
        .R_VALID(r_valid),
        .R_READY(r_ready)
    );

    //=============================================================
    //                        Clock & Reset
    //=============================================================
    initial ACLK = 1'b0;
    always #(CLK_PERIOD / 2.0) ACLK = ~ACLK;

    task automatic drive_reset();
        req_valid = 1'b0;
        req_write = 1'b0;
        req_addr = '0;
        req_wdata = '0;
        req_wstrb = '0;
        invalidate_valid = 1'b0;

        ARESETn = 1'b1;
        force ACLK = 1'b0;
        #20 ARESETn = 1'b0;
        #20 ARESETn = 1'b1;
        release ACLK;
        @(negedge ACLK);
    endtask

    function automatic logic chance(input int percent);
        return ($urandom_range(99) < percent);
    endfunction

    //=============================================================
    //                    Memory with Random Delay
    //=============================================================
    always_ff @(posedge ACLK or negedge ARESETn) begin : WRITE_SLAVE
        store_t store;

        if(!ARESETn) begin
            aw_ready <= 1'b0;
            w_ready <= 1'b0;
            b_valid <= 1'b0;
            b_resp <= AXI_OKAY;
            aw_seen <= 1'b0;
            w_seen <= 1'b0;
        end
        else begin
            aw_ready <= 1'b0;
            w_ready <= 1'b0;
            if(!aw_seen && !aw_ready) aw_ready <= chance(busy_percent);
            if(!w_seen && !w_ready) w_ready <= chance(busy_percent);

            if(aw_valid && aw_ready) begin
                aw_seen <= 1'b1;
                write_addr <= aw_addr;
            end

            if(w_valid && w_ready) begin
                w_seen <= 1'b1;
                write_data <= w_data;
                write_strb <= w_strb;
            end

            if(aw_seen && w_seen && !b_valid && chance(busy_percent)) begin
                b_valid <= 1'b1;
                b_resp <= (write_addr >= ERROR_BASE)? AXI_DECERR : AXI_OKAY;
                store = expected_stores.pop_front();
                if((write_addr != {store.addr[31:2], 2'b00}) || (write_data != store.data) || (write_strb != store.strb))
                    $fatal(1, "[ERROR]: Store at %08h reached memory out of order", write_addr);
                for(int i = 0; i < 4; i++) begin
                    if(write_strb[i] && (write_addr < ERROR_BASE)) memory[write_addr[15:2]][i*8 +: 8] <= write_data[i*8 +: 8];
                end
            end

            if(b_valid && b_ready) begin
                b_valid <= 1'b0;
                aw_seen <= 1'b0;
                w_seen <= 1'b0;
            end
        end
    end

    always_ff @(posedge ACLK or negedge ARESETn) begin : READ_SLAVE
        if(!ARESETn) begin
            ar_ready <= 1'b0;
            r_valid <= 1'b0;
            r_last <= 1'b0;
            r_resp <= AXI_OKAY;
            r_data <= '0;
            read_active <= 1'b0;
            read_beat <= '0;
        end
        else begin
            ar_ready <= !read_active && !ar_ready && chance(busy_percent);

            if(ar_valid && ar_ready) begin
                read_active <= 1'b1;
                read_addr <= ar_addr;
                read_beat <= '0;
                refill_count++;
                if(!write_idle) overtake_count++;
            end

            if(r_valid && r_ready) begin
                r_valid <= 1'b0;
                if(r_last) read_active <= 1'b0;
            end

            if(read_active && (!r_valid || (r_ready && !r_last)) && chance(busy_percent)) begin
                r_valid <= 1'b1;
                r_last <= (read_beat == 3'd7);
                r_resp <= (read_addr >= ERROR_BASE)? AXI_DECERR : AXI_OKAY;
                r_data <= memory[read_addr[15:2] + read_beat];
                read_beat <= read_beat + 3'd1;
            end
        end
    end

    //=============================================================
    //                          Scoreboard
    //=============================================================
    always @(negedge ACLK) rsp_ready = chance(80);

    always @(posedge ACLK) begin : REQUEST_MONITOR
        response_t response;
        store_t store;

        if(ARESETn && req_valid && req_ready) begin
            response.addr = req_addr;
            response.data = reference[req_addr[15:2]];
            response.write = req_write;
            response.error = (req_addr >= ERROR_BASE);
            if(req_posted != (req_write && (req_addr < POSTED_BYTES))) $fatal(1, "[ERROR]: Wrong CPU_REQ_POSTED at %08h", req_addr);
            if(!req_posted) expected_responses.push_back(response);

            if(req_write) begin
                store.addr = req_addr;
                store.data = req_wdata;
                store.strb = req_wstrb;
                expected_stores.push_back(store);
                for(int i = 0; i < 4; i++) begin
                    if(req_wstrb[i] && !response.error) reference[req_addr[15:2]][i*8 +: 8] = req_wdata[i*8 +: 8];
                end
            end

            if(!req_write) load_count++;
            else if(req_posted) posted_count++;
            else waited_count++;
        end
    end

    // Runs after the request monitor: a response never belongs to a request
    // that is accepted in the same cycle.
    always @(posedge ACLK) begin : RESPONSE_MONITOR
        response_t response;

        if(ARESETn && rsp_valid && rsp_ready) begin
            if(expected_responses.size() == 0) $fatal(1, "[ERROR]: Response without a request");
            response = expected_responses.pop_front();
            if(rsp_error != response.error) $fatal(1, "[ERROR]: Wrong error flag at %08h", response.addr);
            if(!response.write && !response.error && (rsp_data !== response.data))
                $fatal(1, "[ERROR]: Load at %08h returned %08h, expected %08h", response.addr, rsp_data, response.data);
        end
    end

    //=============================================================
    //                            Stimulus
    //=============================================================
    // Four sets and a few tags, so that lines are evicted often and most
    // accesses meet an older store to the same word, line or set.
    function automatic logic [31:0] random_address();
        logic [31:0] address;
        address = {16'd0, 5'd0, 4'd0, 2'($urandom_range(3)), 3'($urandom_range(7)), 2'b00};
        address[13:11] = 3'($urandom_range(3));
        if(chance(6)) address[14] = 1'b1;
        else if(chance(3)) address[15] = 1'b1;
        return address;
    endfunction

    task automatic drive_request();
        req_valid = 1'b1;
        req_write = chance(50);
        // Often the same word again: the load then meets the store in front.
        if(!chance(35)) req_addr = random_address();
        req_wdata = $urandom();
        req_wstrb = (chance(50))? 4'b1111 : 4'($urandom_range(15, 1));
        do @(posedge ACLK); while(!req_ready);
        @(negedge ACLK);
        req_valid = 1'b0;
    endtask

    task automatic drain();
        int wait_cycles;
        wait_cycles = 0;
        while(!write_idle || (expected_responses.size() != 0)) begin
            @(negedge ACLK);
            wait_cycles++;
            if(wait_cycles > 20000) $fatal(1, "[ERROR]: The cache does not become idle");
        end
    endtask

    initial begin : WATCHDOG
        int stuck_cycles;
        stuck_cycles = 0;
        forever begin
            @(posedge ACLK);
            if(req_valid && !req_ready) stuck_cycles++;
            else stuck_cycles = 0;
            if(stuck_cycles > 20000) $fatal(1, "[ERROR]: Request at %08h is never accepted", req_addr);
        end
    end

    //=============================================================
    //                          Main Flow
    //=============================================================
    initial begin : MAIN_FLOW
        seed = 1;
        requests = 200000;
        busy_percent = 50;
        idle_percent = 20;
        void'($value$plusargs("SEED=%d", seed));
        void'($value$plusargs("REQUESTS=%d", requests));
        process::self().srandom(seed);

        for(int i = 0; i < MEM_WORDS; i++) begin
            memory[i] = $urandom();
            reference[i] = memory[i];
        end
        drive_reset();

        for(int i = 0; i < requests; i++) begin
            // Change the speed of the memory and of the CPU from time to time.
            if(i % 500 == 0) begin
                busy_percent = (chance(25))? 100 : $urandom_range(90, 5);
                idle_percent = (chance(50))? 0 : $urandom_range(80);
            end
            while(chance(idle_percent)) @(negedge ACLK);
            drive_request();

            if(chance(1)) begin
                invalidate_valid = 1'b1;
                do @(posedge ACLK); while(!invalidate_ready);
                if(expected_stores.size() != 0) $fatal(1, "[ERROR]: Invalidated before the stores reached memory");
                @(negedge ACLK);
                invalidate_valid = 1'b0;
            end
        end

        drain();
        if(expected_stores.size() != 0) $fatal(1, "[ERROR]: WRITE_IDLE is high, but a store is missing");
        for(int i = 0; i < MEM_WORDS; i++) begin
            if(memory[i] !== reference[i]) $fatal(1, "[ERROR]: Memory differs at %08h", i * 4);
        end
        $display("[INFO] %0d loads, %0d posted stores, %0d waited stores, %0d refills, %0d passed older stores",
            load_count, posted_count, waited_count, refill_count, overtake_count);
        $display("[RESULT] PASS");
        $finish;
    end

    //=============================================================
    //                 SystemVerilog Assertion
    //=============================================================
    S_AW_STABLE: assert property(
        @(posedge ACLK) disable iff(!ARESETn)
        aw_valid && !aw_ready |=> aw_valid && $stable(aw_addr)
    )
    else $fatal(1, "[ERROR]: AW changed before AW_READY.");

    S_W_STABLE: assert property(
        @(posedge ACLK) disable iff(!ARESETn)
        w_valid && !w_ready |=> w_valid && $stable({w_data, w_strb})
    )
    else $fatal(1, "[ERROR]: W changed before W_READY.");

    S_AR_STABLE: assert property(
        @(posedge ACLK) disable iff(!ARESETn)
        ar_valid && !ar_ready |=> ar_valid && $stable(ar_addr)
    )
    else $fatal(1, "[ERROR]: AR changed before AR_READY.");

    S_RSP_STABLE: assert property(
        @(posedge ACLK) disable iff(!ARESETn)
        rsp_valid && !rsp_ready |=> rsp_valid && $stable({rsp_data, rsp_error})
    )
    else $fatal(1, "[ERROR]: Response changed before CPU_RSP_READY.");

    CHECK_STORE_SPACE: assert property(
        @(posedge ACLK) disable iff(!ARESETn)
        u_dut.store_valid |-> (u_dut.u_store_buffer.count < 8)
    )
    else $fatal(1, "[ERROR]: Store buffer overflow.");

endmodule
