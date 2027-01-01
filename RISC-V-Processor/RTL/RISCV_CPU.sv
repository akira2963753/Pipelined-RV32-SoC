/******************************************************************************
* Copyright (C) 2026 Marco
*
* File Name:    RISCV_CPU.sv
* Project:      Five-Stage Pipelined RISC-V CPU
* Module:       RISCV_CPU
* Author:       Marco <harry2963753@gmail.com>
*
******************************************************************************/

`timescale 1ns/1ps

`include "SYSTEM_DEF.vh"

import AXI4_PKG::*;
import CPU_PKG::*;

module RISCV_CPU #(
    parameter logic [31:0] RESET_VECTOR = 32'h0000_0000,
    parameter logic [32:0] MEM_BYTES = 33'd196608
) (
    input ACLK,
    input ARESETn,

    // I-Cache AXI4 Interface
    output logic [`AXI_ID_W-1:0] I_AR_ID,
    output logic [`ADDR_W-1:0] I_AR_ADDR,
    output logic [7:0] I_AR_LEN,
    output logic [2:0] I_AR_SIZE,
    output logic [1:0] I_AR_BURST,
    output logic I_AR_LOCK,
    output logic [3:0] I_AR_CACHE,
    output logic [2:0] I_AR_PROT,
    output logic [3:0] I_AR_QOS,
    output logic I_AR_VALID,
    input I_AR_READY,
    input [`AXI_ID_W-1:0] I_R_ID,
    input [`DATA_W-1:0] I_R_DATA,
    input resp_type I_R_RESP,
    input I_R_LAST,
    input I_R_VALID,
    output logic I_R_READY,

    // D-Cache AXI4 Interface
    output logic [`AXI_ID_W-1:0] D_AW_ID,
    output logic [`ADDR_W-1:0] D_AW_ADDR,
    output logic [7:0] D_AW_LEN,
    output logic [2:0] D_AW_SIZE,
    output logic [1:0] D_AW_BURST,
    output logic D_AW_LOCK,
    output logic [3:0] D_AW_CACHE,
    output logic [2:0] D_AW_PROT,
    output logic [3:0] D_AW_QOS,
    output logic D_AW_VALID,
    input D_AW_READY,
    output logic [`DATA_W-1:0] D_W_DATA,
    output logic [`DATA_W/8-1:0] D_W_STRB,
    output logic D_W_LAST,
    output logic D_W_VALID,
    input D_W_READY,
    input [`AXI_ID_W-1:0] D_B_ID,
    input resp_type D_B_RESP,
    input D_B_VALID,
    output logic D_B_READY,
    output logic [`AXI_ID_W-1:0] D_AR_ID,
    output logic [`ADDR_W-1:0] D_AR_ADDR,
    output logic [7:0] D_AR_LEN,
    output logic [2:0] D_AR_SIZE,
    output logic [1:0] D_AR_BURST,
    output logic D_AR_LOCK,
    output logic [3:0] D_AR_CACHE,
    output logic [2:0] D_AR_PROT,
    output logic [3:0] D_AR_QOS,
    output logic D_AR_VALID,
    input D_AR_READY,
    input [`AXI_ID_W-1:0] D_R_ID,
    input [`DATA_W-1:0] D_R_DATA,
    input resp_type D_R_RESP,
    input D_R_LAST,
    input D_R_VALID,
    output logic D_R_READY,

    output logic [31:0] PC_OUT
);

    //=============================================================
    //                     Signal Declaration
    //=============================================================
    // Pipeline control
    logic advance;
    logic load_use_stall;
    logic ex_ready;
    logic mem_ready;
    logic ex_redirect;
    logic mem_redirect;
    logic [31:0] mem_redirect_pc;

    // IF stage
    logic [31:0] fetch_pc;
    logic [31:0] predict_pc;
    logic bht_taken;
    logic btb_hit;
    logic btb_jump;
    logic [31:2] btb_target;
    logic fetch_hold;
    logic i_req_valid;
    logic i_req_ready;
    logic i_rsp_valid;
    logic i_rsp_ready;
    logic [31:0] i_rsp_data;
    logic i_rsp_error;
    logic i_invalidate_ready;
    if_id_t if_packet;

    // ID stage
    if_id_t id_packet;
    ctrl_t id_ctrl;
    logic [31:0] id_imm;
    logic [31:0] id_rs1_data;
    logic [31:0] id_rs2_data;
    logic [4:0] id_alu_ctrl;
    logic [1:0] forward_a;
    logic [1:0] forward_b;
    id_ex_t id_next;

    // EX stage
    id_ex_t ex_packet;
    logic [31:0] ex_rs1_data;
    logic [31:0] ex_rs2_data;
    logic [31:0] alu_src1;
    logic [31:0] alu_src2;
    logic [31:0] alu_result;
    logic mdu_start;
    logic mdu_done;
    logic [31:0] mdu_result;
    logic branch_taken;
    logic [31:0] branch_target;
    logic [31:0] ex_next_pc;
    logic branch_mispredict;
    logic target_misaligned;
    logic [1:0] address_offset;
    logic address_misaligned;
    logic branch_update;
    ex_mem_t ex_next;

    // MEM stage
    ex_mem_t mem_packet;
    logic mem_access;
    logic mem_issued;
    logic mem_done;
    logic mem_error;
    logic [31:0] mem_rdata;
    logic access_error;
    logic [31:0] access_rdata;
    logic access_ready;
    logic d_req_valid;
    logic d_req_ready;
    logic d_req_posted;
    logic d_rsp_valid;
    logic [31:0] d_rsp_data;
    logic d_rsp_error;
    logic d_write_idle;
    logic [31:0] store_data;
    logic [3:0] store_strb;
    logic [31:0] load_data;
    logic csr_illegal;
    logic [31:0] csr_read_data;
    logic [31:0] trap_vector;
    logic [31:0] return_pc;
    logic mem_exception;
    cause_t mem_cause;
    logic [31:0] mem_tval;
    logic mem_serialize;
    mem_wb_t mem_next;

    // WB stage
    mem_wb_t wb_packet;

    //=============================================================
    //                      Pipeline Control
    //=============================================================
    // ID, EX, MEM and WB move together. The frontend is decoupled: a fetch
    // miss only inserts bubbles and never freezes older instructions.
    assign ex_ready = !(ex_packet.valid && ex_packet.ctrl.mdu) || mdu_done;
    assign advance = mem_ready && (ex_ready || mem_serialize);
    assign mem_redirect = advance && mem_serialize;
    assign ex_redirect = advance && !mem_serialize && ex_packet.valid &&
                         !ex_next.exception && branch_mispredict;

    assign PC_OUT = fetch_pc;

    //=============================================================
    //               IF: Fetch and Branch Prediction
    //=============================================================
    assign predict_pc = (btb_hit && (btb_jump || bht_taken))? {btb_target, 2'b00} : fetch_pc + 32'd4;

    // FENCE.I stops fetching until the I-Cache has drained and invalidated.
    assign fetch_hold = mem_packet.valid && !mem_packet.exception && mem_packet.ctrl.fence_i;

    Fetch_Unit #(
        .RESET_VECTOR(RESET_VECTOR)
    ) u_fetch_unit (
        .clk(ACLK),
        .rst_n(ARESETn),
        .redirect(mem_redirect || ex_redirect),
        .redirect_pc((mem_redirect)? mem_redirect_pc : ex_next_pc),
        .hold(fetch_hold),
        .decode_ready(advance && !load_use_stall),
        .predict_pc(predict_pc),
        .cache_req_ready(i_req_ready),
        .cache_rsp_valid(i_rsp_valid),
        .cache_rsp_data(i_rsp_data),
        .cache_rsp_error(i_rsp_error),
        .cache_req_valid(i_req_valid),
        .fetch_pc(fetch_pc),
        .cache_rsp_ready(i_rsp_ready),
        .fetch_packet(if_packet)
    );

    assign branch_update = advance && !mem_serialize && ex_packet.valid && !ex_next.exception &&
                           (ex_packet.ctrl.branch || ex_packet.ctrl.jump);

    BHT #(
        .ENTRIES(`BHT_SIZE)
    ) u_bht (
        .clk(ACLK),
        .rst_n(ARESETn),
        .fetch_index(fetch_pc[2 +: `BHT_PC_WIDTH]),
        .update_valid(branch_update && ex_packet.ctrl.branch),
        .update_index(ex_packet.pc[2 +: `BHT_PC_WIDTH]),
        .update_taken(branch_taken),
        .predict_taken(bht_taken)
    );

    BTB #(
        .ENTRIES(`BTB_SIZE)
    ) u_btb (
        .clk(ACLK),
        .rst_n(ARESETn),
        .fetch_pc(fetch_pc[31:2]),
        .update_valid(branch_update && branch_taken),
        .update_pc(ex_packet.pc[31:2]),
        .update_target(branch_target[31:2]),
        .update_jump(ex_packet.ctrl.jump),
        .hit(btb_hit),
        .hit_jump(btb_jump),
        .target(btb_target)
    );

    I_Cache #(
        .DATA_W(`DATA_W),
        .ADDR_W(`ADDR_W),
        .ID_W(`AXI_ID_W),
        .SET(`SET_NUM),
        .BLOCK_WORD_SIZE(`BLOCK_WORD_SIZE)
    ) u_i_cache (
        .ACLK(ACLK),
        .ARESETn(ARESETn),
        .CPU_REQ_VALID(i_req_valid),
        .CPU_REQ_READY(i_req_ready),
        .CPU_REQ_ADDR(fetch_pc),
        .CPU_RSP_VALID(i_rsp_valid),
        .CPU_RSP_READY(i_rsp_ready),
        .CPU_RSP_DATA(i_rsp_data),
        .CPU_RSP_ERROR(i_rsp_error),
        .INVALIDATE_VALID(fetch_hold && d_write_idle),
        .INVALIDATE_READY(i_invalidate_ready),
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
        .R_READY(I_R_READY)
    );

    IF_ID u_if_id (
        .clk(ACLK),
        .rst_n(ARESETn),
        .stall(!advance || load_use_stall),
        .flush(mem_redirect || ex_redirect),
        .in_data(if_packet),
        .out_data(id_packet)
    );

    //=============================================================
    //                ID: Decode and Register Read
    //=============================================================
    Control u_control (
        .instr(id_packet.instr),
        .ctrl(id_ctrl)
    );

    ImmGen u_imm_gen (
        .Instr(id_packet.instr),
        .Imm_Type(id_ctrl.imm_type),
        .Imm(id_imm)
    );

    ALU_Control u_alu_control (
        .alu_op(id_ctrl.alu_op),
        .funct3(id_packet.instr[14:12]),
        .funct7_alt(id_packet.instr[30]),
        .alu_ctrl(id_alu_ctrl)
    );

    RF u_register_file (
        .clk(ACLK),
        .rst_n(ARESETn),
        .write_en(wb_packet.valid && wb_packet.reg_write),
        .rs1_addr(id_packet.instr[19:15]),
        .rs2_addr(id_packet.instr[24:20]),
        .rd_addr(wb_packet.rd_addr),
        .rd_data(wb_packet.data),
        .rs1_data(id_rs1_data),
        .rs2_data(id_rs2_data)
    );

    Hazard_Unit u_hazard_unit (
        .id_uses_rs1(id_packet.valid && id_ctrl.uses_rs1),
        .id_uses_rs2(id_packet.valid && id_ctrl.uses_rs2),
        .id_rs1_addr(id_packet.instr[19:15]),
        .id_rs2_addr(id_packet.instr[24:20]),
        .ex_late_result(ex_packet.valid && (ex_packet.ctrl.wb_sel != WB_RESULT)),
        .ex_rd_addr(ex_packet.instr[11:7]),
        .load_use_stall(load_use_stall)
    );

    // The selects are registered with the instruction. All stages move
    // together, so the producer now in EX is in MEM one step later, and the
    // producer now in MEM is in WB.
    Forwarding_Unit u_forwarding_unit (
        .id_rs1_addr((id_ctrl.uses_rs1)? id_packet.instr[19:15] : 5'd0),
        .id_rs2_addr((id_ctrl.uses_rs2)? id_packet.instr[24:20] : 5'd0),
        .ex_reg_write(ex_packet.valid && ex_packet.ctrl.reg_write),
        .ex_rd_addr(ex_packet.instr[11:7]),
        .mem_reg_write(mem_packet.valid && mem_packet.ctrl.reg_write),
        .mem_rd_addr(mem_packet.instr[11:7]),
        .forward_a(forward_a),
        .forward_b(forward_b)
    );

    always_comb begin
        id_next = '0;
        id_next.valid = id_packet.valid && !load_use_stall;
        id_next.pc = id_packet.pc;
        id_next.predict_pc = id_packet.predict_pc;
        id_next.instr = id_packet.instr;
        // LUI and JAL reuse the rs1 field for the immediate, so it must read as zero.
        id_next.rs1_data = (id_ctrl.uses_rs1)? id_rs1_data : 32'd0;
        id_next.rs2_data = id_rs2_data;
        id_next.imm = id_imm;
        id_next.forward_a = forward_a;
        id_next.forward_b = forward_b;
        id_next.alu_ctrl = id_alu_ctrl;
        id_next.ctrl = id_ctrl;
        if(id_packet.fetch_error) begin
            id_next.exception = 1'b1;
            id_next.cause = CAUSE_FETCH_ACCESS;
            id_next.tval = id_packet.pc;
        end
        else if(id_ctrl.illegal) begin
            id_next.exception = 1'b1;
            id_next.cause = CAUSE_ILLEGAL;
            id_next.tval = id_packet.instr;
        end
        else if(id_ctrl.ebreak) begin
            id_next.exception = 1'b1;
            id_next.cause = CAUSE_BREAKPOINT;
            id_next.tval = id_packet.pc;
        end
        else if(id_ctrl.ecall) begin
            id_next.exception = 1'b1;
            id_next.cause = CAUSE_ECALL_M;
        end

        // A faulting instruction must not start an MDU operation or a hazard stall.
        if(id_next.exception) id_next.ctrl = '0;
    end

    ID_EX u_id_ex (
        .clk(ACLK),
        .rst_n(ARESETn),
        .stall(!advance),
        .flush(mem_redirect || ex_redirect),
        .in_data(id_next),
        .out_data(ex_packet)
    );

    //=============================================================
    //               EX: Execute and Branch Resolve
    //=============================================================
    assign ex_rs1_data = (ex_packet.forward_a[1])? mem_packet.result :
                         (ex_packet.forward_a[0])? wb_packet.data : ex_packet.rs1_data;
    assign ex_rs2_data = (ex_packet.forward_b[1])? mem_packet.result :
                         (ex_packet.forward_b[0])? wb_packet.data : ex_packet.rs2_data;
    assign alu_src1 = (ex_packet.ctrl.src1_pc)? ex_packet.pc : ex_rs1_data;
    assign alu_src2 = (ex_packet.ctrl.src2_imm)? ex_packet.imm : ex_rs2_data;

    ALU u_alu (
        .src1(alu_src1),
        .src2(alu_src2),
        .alu_ctrl(ex_packet.alu_ctrl),
        .result(alu_result)
    );

    assign mdu_start = ex_packet.valid && ex_packet.ctrl.mdu;

    MDU u_mdu (
        .clk(ACLK),
        .rst_n(ARESETn),
        .start(mdu_start),
        .accept(advance),
        .flush(mem_redirect),
        .funct3(ex_packet.instr[14:12]),
        .rs1_data(ex_rs1_data),
        .rs2_data(ex_rs2_data),
        .done(mdu_done),
        .result(mdu_result)
    );

    BPU u_bpu (
        .funct3(ex_packet.instr[14:12]),
        .branch(ex_packet.ctrl.branch),
        .jump(ex_packet.ctrl.jump),
        .jalr(ex_packet.ctrl.jalr),
        .pc(ex_packet.pc),
        .predict_pc(ex_packet.predict_pc),
        .rs1_data(ex_rs1_data),
        .rs2_data(ex_rs2_data),
        .imm(ex_packet.imm),
        .taken(branch_taken),
        .target_pc(branch_target),
        .next_pc(ex_next_pc),
        .mispredict(branch_mispredict)
    );

    assign target_misaligned = branch_taken && branch_target[1];
    // A separate 2-bit sum keeps the ALU result mux out of the redirect path.
    assign address_offset = ex_rs1_data[1:0] + ex_packet.imm[1:0];
    assign address_misaligned = ((ex_packet.instr[13:12] == 2'b01) && address_offset[0]) ||
                                ((ex_packet.instr[13:12] == 2'b10) && (address_offset != 2'b00));

    always_comb begin
        ex_next = '0;
        ex_next.valid = ex_packet.valid;
        ex_next.pc = ex_packet.pc;
        ex_next.instr = ex_packet.instr;
        ex_next.ctrl = ex_packet.ctrl;
        ex_next.operand = (ex_packet.ctrl.csr)? ex_rs1_data : ex_rs2_data;
        ex_next.exception = ex_packet.exception;
        ex_next.cause = ex_packet.cause;
        ex_next.tval = ex_packet.tval;

        if(ex_packet.ctrl.jump) ex_next.result = ex_packet.pc + 32'd4;
        else if(ex_packet.ctrl.mdu) ex_next.result = mdu_result;
        else ex_next.result = alu_result;

        if(target_misaligned) begin
            ex_next.exception = 1'b1;
            ex_next.cause = CAUSE_FETCH_MISALIGNED;
            ex_next.tval = branch_target;
        end
        else if((ex_packet.ctrl.mem_read || ex_packet.ctrl.mem_write) && address_misaligned) begin
            ex_next.exception = 1'b1;
            ex_next.cause = (ex_packet.ctrl.mem_read)? CAUSE_LOAD_MISALIGNED : CAUSE_STORE_MISALIGNED;
            ex_next.tval = alu_result;
        end
    end

    EX_MEM u_ex_mem (
        .clk(ACLK),
        .rst_n(ARESETn),
        .stall(!advance),
        .flush(mem_redirect),
        .in_data(ex_next),
        .out_data(mem_packet)
    );

    //=============================================================
    //                MEM: Memory Access and Commit
    //=============================================================
    assign mem_access = mem_packet.valid && !mem_packet.exception &&
                        (mem_packet.ctrl.mem_read || mem_packet.ctrl.mem_write);
    assign d_req_valid = mem_access && !mem_issued;

    // The access can finish while an MDU operation still blocks EX, so its
    // response is kept until the whole pipeline advances.
    always_ff @(posedge ACLK or negedge ARESETn) begin
        if(!ARESETn) begin
            mem_issued <= 1'b0;
            mem_done <= 1'b0;
            mem_error <= 1'b0;
            mem_rdata <= '0;
        end
        else if(advance) begin
            mem_issued <= 1'b0;
            mem_done <= 1'b0;
        end
        else begin
            if(d_req_valid && d_req_ready) mem_issued <= 1'b1;
            if(d_req_posted) begin
                mem_done <= 1'b1;
                mem_error <= 1'b0;
            end
            if(d_rsp_valid) begin
                mem_done <= 1'b1;
                mem_error <= d_rsp_error;
                mem_rdata <= d_rsp_data;
            end
        end
    end

    assign access_ready = mem_done || d_rsp_valid || d_req_posted;
    assign access_error = mem_access && ((mem_done)? mem_error : (d_rsp_valid && d_rsp_error));
    assign access_rdata = (mem_done)? mem_rdata : d_rsp_data;

    always_comb begin
        mem_ready = 1'b1;
        if(mem_access) mem_ready = access_ready;
        else if(fetch_hold) mem_ready = i_invalidate_ready && d_write_idle;
    end

    SDU u_store_data_unit (
        .size(mem_packet.instr[13:12]),
        .byte_offset(mem_packet.result[1:0]),
        .rs2_data(mem_packet.operand),
        .store_data(store_data),
        .store_strb(store_strb)
    );

    D_Cache #(
        .DATA_W(`DATA_W),
        .ADDR_W(`ADDR_W),
        .ID_W(`AXI_ID_W),
        .SET(`SET_NUM),
        .BLOCK_WORD_SIZE(`BLOCK_WORD_SIZE),
        .STORE_DEPTH(`STORE_DEPTH),
        .POSTED_BYTES(MEM_BYTES)
    ) u_d_cache (
        .ACLK(ACLK),
        .ARESETn(ARESETn),
        .CPU_REQ_VALID(d_req_valid),
        .CPU_REQ_READY(d_req_ready),
        .CPU_REQ_POSTED(d_req_posted),
        .CPU_REQ_ADDR(mem_packet.result),
        .CPU_REQ_WRITE(mem_packet.ctrl.mem_write),
        .CPU_REQ_WDATA(store_data),
        .CPU_REQ_WSTRB(store_strb),
        .CPU_RSP_VALID(d_rsp_valid),
        .CPU_RSP_READY(1'b1),
        .CPU_RSP_DATA(d_rsp_data),
        .CPU_RSP_ERROR(d_rsp_error),
        .WRITE_IDLE(d_write_idle),
        .INVALIDATE_VALID(1'b0),
        .INVALIDATE_READY(),
        .AW_ID(D_AW_ID),
        .AW_ADDR(D_AW_ADDR),
        .AW_LEN(D_AW_LEN),
        .AW_SIZE(D_AW_SIZE),
        .AW_BURST(D_AW_BURST),
        .AW_LOCK(D_AW_LOCK),
        .AW_CACHE(D_AW_CACHE),
        .AW_PROT(D_AW_PROT),
        .AW_QOS(D_AW_QOS),
        .AW_VALID(D_AW_VALID),
        .AW_READY(D_AW_READY),
        .W_DATA(D_W_DATA),
        .W_STRB(D_W_STRB),
        .W_LAST(D_W_LAST),
        .W_VALID(D_W_VALID),
        .W_READY(D_W_READY),
        .B_ID(D_B_ID),
        .B_RESP(D_B_RESP),
        .B_VALID(D_B_VALID),
        .B_READY(D_B_READY),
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
        .R_READY(D_R_READY)
    );

    LDU u_load_data_unit (
        .funct3(mem_packet.instr[14:12]),
        .byte_offset(mem_packet.result[1:0]),
        .mem_data(access_rdata),
        .load_data(load_data)
    );

    CSR u_csr (
        .clk(ACLK),
        .rst_n(ARESETn),
        .access(mem_packet.valid && !mem_packet.exception && mem_packet.ctrl.csr),
        .commit(advance),
        .addr(mem_packet.instr[31:20]),
        .funct3(mem_packet.instr[14:12]),
        .rs1_field(mem_packet.instr[19:15]),
        .rs1_data(mem_packet.operand),
        .retire(advance && mem_packet.valid && !mem_exception),
        .trap(advance && mem_exception),
        .trap_pc(mem_packet.pc),
        .trap_cause(mem_cause),
        .trap_value(mem_tval),
        .mret(advance && mem_packet.valid && !mem_exception && mem_packet.ctrl.mret),
        .illegal(csr_illegal),
        .read_data(csr_read_data),
        .trap_vector(trap_vector),
        .return_pc(return_pc)
    );

    always_comb begin
        mem_exception = mem_packet.valid && mem_packet.exception;
        mem_cause = mem_packet.cause;
        mem_tval = mem_packet.tval;
        if(csr_illegal) begin
            mem_exception = 1'b1;
            mem_cause = CAUSE_ILLEGAL;
            mem_tval = mem_packet.instr;
        end
        else if(access_error) begin
            mem_exception = 1'b1;
            mem_cause = (mem_packet.ctrl.mem_read)? CAUSE_LOAD_ACCESS : CAUSE_STORE_ACCESS;
            mem_tval = mem_packet.result;
        end
    end

    // These instructions discard everything younger and restart the frontend.
    assign mem_serialize = mem_exception ||
                           (mem_packet.valid && (mem_packet.ctrl.mret || mem_packet.ctrl.fence_i));

    always_comb begin
        mem_redirect_pc = mem_packet.pc + 32'd4;
        if(mem_exception) mem_redirect_pc = trap_vector;
        else if(mem_packet.ctrl.mret) mem_redirect_pc = return_pc;
    end

    always_comb begin
        mem_next = '0;
        mem_next.valid = mem_packet.valid && !mem_exception;
        mem_next.reg_write = mem_packet.ctrl.reg_write;
        mem_next.rd_addr = mem_packet.instr[11:7];
        case(mem_packet.ctrl.wb_sel)
            WB_LOAD: mem_next.data = load_data;
            WB_CSR: mem_next.data = csr_read_data;
            default: mem_next.data = mem_packet.result;
        endcase
    end

    MEM_WB u_mem_wb (
        .clk(ACLK),
        .rst_n(ARESETn),
        .stall(!advance),
        .flush(1'b0),
        .in_data(mem_next),
        .out_data(wb_packet)
    );

endmodule
