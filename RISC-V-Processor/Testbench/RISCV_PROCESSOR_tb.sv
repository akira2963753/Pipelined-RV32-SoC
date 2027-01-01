/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    RISCV_PROCESSOR_tb.sv
* Project:      Five-Stage Pipelined RISC-V CPU
* Module:       RISCV_PROCESSOR_tb
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

// Plusargs:
//   +IMAGE=<file>       32-bit readmemh image, word 0 is address 0
//   +TOHOST=<hex>       store address that ends the test (1 = pass, other = fail)
//   +CONSOLE=<hex>      store address whose low byte is printed
//   +DUMP=<file>        whole memory, written after the test
//   +MAX_CYCLES=<dec>   watchdog limit
//   +TRACE=<file>       one line per committed instruction (RTL only)
//
// Defines:
//   GATE         the DUT is a netlist whose memory module is still the RTL
//   TIMING_SIM   with GATE: the DUT is the flat timing netlist, including the
//                block RAMs
module RISCV_PROCESSOR_tb #(
    parameter int MEM_DEPTH = 49152,
    parameter logic [31:0] RESET_VECTOR = 32'h0000_0000,
    parameter real CLK_PERIOD = 4.0
);

    localparam int BANK_DEPTH = 16384; // Bank size of Unified_BRAM

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    logic ACLK;
    logic ARESETn;
    logic [31:0] PC_OUT;

    string image_file;
    string dump_file;
    string console_line;
    logic [31:0] tohost_addr;
    logic [31:0] console_addr;
    logic [31:0] store_addr, store_data;
    logic [31:0] tohost_value;
    int max_cycles;
    int cycle_count;
    int dump_fd;
    logic test_done;
    logic sample_clk, memory_clk, memory_write;
    logic [31:0] memory_image [0:MEM_DEPTH-1];
    event load_memory;
    event save_memory;

    //=============================================================
    //                             DUT
    //=============================================================
    `ifdef GATE
        RISCV_PROCESSOR u_dut (
            .ACLK(ACLK),
            .ARESETn(ARESETn),
            .PC_OUT(PC_OUT),
            .UART_TXD()
        );
    `else
        RISCV_PROCESSOR #(
            .MEM_DEPTH(MEM_DEPTH),
            .RESET_VECTOR(RESET_VECTOR)
        ) u_dut (
            .ACLK(ACLK),
            .ARESETn(ARESETn),
            .PC_OUT(PC_OUT),
            .UART_TXD()
        );
    `endif

    //=============================================================
    //                        Clock & Reset
    //=============================================================
    initial ACLK = 1'b0;
    always #(CLK_PERIOD / 2.0) ACLK = ~ACLK;

    // The gate-level netlist holds its global reset for the first 100 ns.
    task automatic drive_reset();
        ARESETn = 1'b1;
        force ACLK = 1'b0;
        #20 ARESETn = 1'b0;
        #120 ARESETn = 1'b1;
        release ACLK;
        @(negedge ACLK);
    endtask

    //=============================================================
    //                      Memory Mapped Host
    //=============================================================
    // The timing netlist is flat, so ACT/Timing_Test.py generates this access.
    `ifdef TIMING_SIM
        `include "timing_memory.svh"
        // Sample when the clock reaches its first load: the write port already
        // meets setup, and no flip-flop has launched the next value yet.
        always @(memory_clk) sample_clk <= #(MEMORY_CLK_DELAY) memory_clk;
    `else
        assign memory_write = u_dut.u_memory.port_b_en && (u_dut.u_memory.port_b_we != 4'b0000);
        assign store_addr = {u_dut.u_memory.port_b_addr, 2'b00};
        assign store_data = u_dut.u_memory.port_b_wdata;
        assign sample_clk = ~ACLK;
    `endif

    always @(posedge sample_clk) begin
        if(ARESETn && !test_done && memory_write) begin
            if(store_addr == tohost_addr) begin
                tohost_value = store_data;
                test_done = 1'b1;
            end
            else if(store_addr == console_addr) begin
                if(store_data[7:0] == 8'h0A) begin
                    $display("[CONSOLE] %s", console_line);
                    console_line = "";
                end
                else console_line = {console_line, string'(store_data[7:0])};
            end
        end
    end

    // A generate scope can only be indexed by a constant, so each bank copies
    // its own part of the image.
    `ifndef TIMING_SIM
        generate
            for(genvar b = 0; b < MEM_DEPTH / BANK_DEPTH; b++) begin : MEMORY_ACCESS
                always @(load_memory) begin
                    for(int i = 0; i < BANK_DEPTH; i++) u_dut.u_memory.BANK[b].mem[i] = memory_image[b*BANK_DEPTH+i];
                end

                always @(save_memory) begin
                    for(int i = 0; i < BANK_DEPTH; i++) memory_image[b*BANK_DEPTH+i] = u_dut.u_memory.BANK[b].mem[i];
                end
            end
        endgenerate
    `endif

    //=============================================================
    //                          Main Flow
    //=============================================================
    initial begin : MAIN_FLOW
        test_done = 1'b0;
        cycle_count = 0;
        console_line = "";
        tohost_addr = 32'hFFFF_FFFC;
        console_addr = 32'hFFFF_FFFC;
        max_cycles = 200000;
        void'($value$plusargs("TOHOST=%h", tohost_addr));
        void'($value$plusargs("CONSOLE=%h", console_addr));
        void'($value$plusargs("MAX_CYCLES=%d", max_cycles));

        if(!$value$plusargs("IMAGE=%s", image_file)) $fatal(1, "[ERROR]: +IMAGE=<file> is required");
        for(int i = 0; i < MEM_DEPTH; i++) memory_image[i] = '0;
        $readmemh(image_file, memory_image);
        // The block RAM cells clear themselves at time zero.
        #1;
        -> load_memory;

        drive_reset();

        while(!test_done && (cycle_count < max_cycles)) begin
            @(negedge ACLK);
            cycle_count++;
        end

        // Let the final memory write reach the array.
        repeat(2) @(negedge ACLK);
        if(console_line != "") $display("[CONSOLE] %s", console_line);

        if($value$plusargs("DUMP=%s", dump_file)) begin
            -> save_memory;
            #1;
            dump_fd = $fopen(dump_file, "w");
            for(int i = 0; i < MEM_DEPTH; i++) $fdisplay(dump_fd, "%08h", memory_image[i]);
            $fclose(dump_fd);
        end

        if(!test_done) $display("[RESULT] TIMEOUT cycles=%0d pc=%08h", cycle_count, PC_OUT);
        else if(tohost_value === 32'd1) $display("[RESULT] PASS cycles=%0d", cycle_count);
        else $display("[RESULT] FAIL cycles=%0d tohost=%08h", cycle_count, tohost_value);
        $finish;
    end

    //=============================================================
    //                        Commit Trace
    //=============================================================
    `ifndef GATE
        string trace_file;
        int trace_fd;

        initial begin
            trace_fd = 0;
            if($value$plusargs("TRACE=%s", trace_file)) trace_fd = $fopen(trace_file, "w");
        end

        always @(negedge ACLK) begin
            if((trace_fd != 0) && u_dut.u_cpu.advance && u_dut.u_cpu.mem_packet.valid) begin
                if(u_dut.u_cpu.mem_exception)
                    $fdisplay(trace_fd, "%08h %08h trap %0d %08h", u_dut.u_cpu.mem_packet.pc, u_dut.u_cpu.mem_packet.instr,
                        u_dut.u_cpu.mem_cause, u_dut.u_cpu.mem_tval);
                else if(u_dut.u_cpu.mem_next.reg_write && (u_dut.u_cpu.mem_next.rd_addr != 5'd0))
                    $fdisplay(trace_fd, "%08h %08h x%0d %08h", u_dut.u_cpu.mem_packet.pc, u_dut.u_cpu.mem_packet.instr,
                        u_dut.u_cpu.mem_next.rd_addr, u_dut.u_cpu.mem_next.data);
                else $fdisplay(trace_fd, "%08h %08h", u_dut.u_cpu.mem_packet.pc, u_dut.u_cpu.mem_packet.instr);
            end
        end
    `endif

    //=============================================================
    //                 SystemVerilog Assertion
    //=============================================================
    `ifndef GATE
        S_I_AR_STABLE: assert property(
            @(posedge ACLK) disable iff(!u_dut.core_rst_n)
            u_dut.I_AR_VALID && !u_dut.I_AR_READY |=> u_dut.I_AR_VALID && $stable({u_dut.I_AR_ADDR, u_dut.I_AR_LEN})
        )
        else $fatal(1, "[ERROR]: Instruction AR changed before AR_READY.");

        S_I_R_STABLE: assert property(
            @(posedge ACLK) disable iff(!u_dut.core_rst_n)
            u_dut.I_R_VALID && !u_dut.I_R_READY |=> u_dut.I_R_VALID && $stable({u_dut.I_R_DATA, u_dut.I_R_LAST})
        )
        else $fatal(1, "[ERROR]: Instruction R changed before R_READY.");

        S_D_AR_STABLE: assert property(
            @(posedge ACLK) disable iff(!u_dut.core_rst_n)
            u_dut.D_AR_VALID && !u_dut.D_AR_READY |=> u_dut.D_AR_VALID && $stable({u_dut.D_AR_ADDR, u_dut.D_AR_LEN})
        )
        else $fatal(1, "[ERROR]: Data AR changed before AR_READY.");

        S_D_R_STABLE: assert property(
            @(posedge ACLK) disable iff(!u_dut.core_rst_n)
            u_dut.D_R_VALID && !u_dut.D_R_READY |=> u_dut.D_R_VALID && $stable({u_dut.D_R_DATA, u_dut.D_R_LAST})
        )
        else $fatal(1, "[ERROR]: Data R changed before R_READY.");

        S_D_AW_STABLE: assert property(
            @(posedge ACLK) disable iff(!u_dut.core_rst_n)
            u_dut.D_AW_VALID && !u_dut.D_AW_READY |=> u_dut.D_AW_VALID && $stable({u_dut.D_AW_ADDR, u_dut.D_AW_LEN})
        )
        else $fatal(1, "[ERROR]: Data AW changed before AW_READY.");

        S_D_W_STABLE: assert property(
            @(posedge ACLK) disable iff(!u_dut.core_rst_n)
            u_dut.D_W_VALID && !u_dut.D_W_READY |=> u_dut.D_W_VALID && $stable({u_dut.D_W_DATA, u_dut.D_W_STRB, u_dut.D_W_LAST})
        )
        else $fatal(1, "[ERROR]: Data W changed before W_READY.");

        S_D_B_STABLE: assert property(
            @(posedge ACLK) disable iff(!u_dut.core_rst_n)
            u_dut.D_B_VALID && !u_dut.D_B_READY |=> u_dut.D_B_VALID && $stable(u_dut.D_B_RESP)
        )
        else $fatal(1, "[ERROR]: Data B changed before B_READY.");

        CHECK_STORE_SPACE: assert property(
            @(posedge ACLK) disable iff(!u_dut.core_rst_n)
            u_dut.u_cpu.u_d_cache.store_valid |-> (u_dut.u_cpu.u_d_cache.u_store_buffer.count < `STORE_DEPTH)
        )
        else $fatal(1, "[ERROR]: Store buffer overflow.");

        CHECK_POSTED_STORE: assert property(
            @(posedge ACLK) disable iff(!u_dut.core_rst_n)
            u_dut.u_cpu.u_d_cache.buffer_done && u_dut.u_cpu.u_d_cache.store_posted |-> !u_dut.u_cpu.u_d_cache.buffer_error
        )
        else $fatal(1, "[ERROR]: A store failed after it was reported complete.");

        CHECK_NO_X_PC: assert property(
            @(posedge ACLK) disable iff(!u_dut.core_rst_n)
            !$isunknown({PC_OUT, u_dut.D_AW_VALID, u_dut.D_AR_VALID, u_dut.I_AR_VALID})
        )
        else $fatal(1, "[ERROR]: Unknown value on PC or AXI VALID.");
    `endif

endmodule
