`timescale 1ns/1ps

module cpu_core #(parameter int unsigned XLEN = common_defs::XLEN,
                   parameter logic [XLEN-1:0] RESET_PC = common_defs::RESET_PC)
  (
    input  logic                 clk,
    input  logic                 rst_n,

    // Instruction cache interface
    output logic                 ic_req_valid,
    input  logic                 ic_req_ready,
    output logic [XLEN-1:0]      ic_req_addr,
    input  logic                 ic_resp_valid,
    input  logic [31:0]          ic_resp_data,
    input  logic                 ic_resp_error,

    // Data cache interface
    output logic                 dc_req_valid,
    input  logic                 dc_req_ready,
    output logic                 dc_req_write,
    output logic [XLEN/8-1:0]    dc_req_wstrb,
    output logic [XLEN-1:0]      dc_req_addr,
    output logic [XLEN-1:0]      dc_req_wdata,
    output logic [2:0]           dc_req_size,
    input  logic                 dc_resp_valid,
    input  logic [XLEN-1:0]      dc_resp_rdata,
    input  logic                 dc_resp_error,

    // Perf events (one-cycle pulses)
    output logic                 perf_if_stall,
    output logic                 perf_mem_stall,
    output logic                 perf_instret,
    output logic                 perf_branch_flush
  );

  import common_defs::*;

  // ---------------------------------------------------------------------------
  // Helper types
  // ---------------------------------------------------------------------------
  typedef enum logic [3:0] {
    ALU_ADD, ALU_SUB, ALU_XOR, ALU_OR, ALU_AND,
    ALU_SLL, ALU_SRL, ALU_SRA, ALU_SLT, ALU_SLTU,
    ALU_PASS_B
  } alu_op_e;

  typedef enum logic [2:0] {
    BR_NONE, BR_EQ, BR_NE, BR_LT, BR_GE, BR_LTU, BR_GEU
  } branch_e;

  typedef enum logic [1:0] {
    SRC_A_RS1, SRC_A_PC, SRC_A_ZERO
  } src_a_e;

  typedef enum logic [1:0] {
    SRC_B_RS2, SRC_B_IMM, SRC_B_FOUR
  } src_b_e;

  typedef struct packed {
    logic       valid;
    logic [31:0] pc;
    logic [31:0] instr;
    logic [4:0] rs1;
    logic [4:0] rs2;
    logic [4:0] rd;
    logic [31:0] rs1_val;
    logic [31:0] rs2_val;
    logic [31:0] imm;
    alu_op_e    alu_op;
    src_a_e     src_a_sel;
    src_b_e     src_b_sel;
    logic       mem_read;
    logic       mem_write;
    logic [2:0] mem_size;
    logic       mem_signed;
    logic       reg_write;
    logic       wb_sel_pc4;
    logic       wb_sel_mem;
    branch_e    branch_type;
    logic       branch_en;
    logic       jump;
    logic       jalr;
  } idex_t;

  typedef struct packed {
    logic       valid;
    logic [31:0] pc;
    logic [31:0] pc_plus4;
    logic [31:0] alu_res;
    logic [31:0] store_val;
    logic [4:0]  rd;
    logic        reg_write;
    logic        wb_sel_pc4;
    logic        wb_sel_mem;
    logic        mem_read;
    logic        mem_write;
    logic [2:0]  mem_size;
    logic        mem_signed;
    logic [1:0]  addr_low;
  } exmem_t;

  typedef struct packed {
    logic       valid;
    logic [4:0] rd;
    logic        reg_write;
    logic        wb_sel_pc4;
    logic        wb_sel_mem;
    logic [31:0] alu_res;
    logic [31:0] pc_plus4;
    logic [31:0] mem_data;
  } memwb_t;

  // ---------------------------------------------------------------------------
  // Register file
  // ---------------------------------------------------------------------------
  logic [31:0] rf [31:0];
  logic [4:0]  wb_rd;
  logic [31:0] wb_data;
  logic        wb_en;

  logic [4:0] if_rs1_idx, if_rs2_idx, if_rd_idx;

  integer i;
  always_ff @(posedge clk) begin
    if (wb_en && (wb_rd != 5'd0)) begin
      rf[wb_rd] <= wb_data;
    end
  end

  // asynchronous read behavior (modeled as combinational)
  logic [31:0] rs1_rdata, rs2_rdata;
  assign rs1_rdata = (if_rs1_idx == 5'd0) ? 32'd0 : rf[if_rs1_idx];
  assign rs2_rdata = (if_rs2_idx == 5'd0) ? 32'd0 : rf[if_rs2_idx];

  // Reset register file
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      for (i = 0; i < 32; i = i + 1)
        rf[i] <= '0;
    end
  end

  // ---------------------------------------------------------------------------
  // IF stage controls
  // ---------------------------------------------------------------------------
  logic [31:0] pc_fetch;
  logic [31:0] next_pc_fetch;
  logic [31:0] fetch_addr_q;
  logic        fetch_active_q;
  logic        drop_resp_q;
  logic        if_buf_valid_q;
  logic [31:0] if_buf_instr_q;
  logic [31:0] if_buf_pc_q;

  logic        ic_req_fire;
  logic        if_buf_take;
  logic        branch_taken_ex;
  logic [31:0] branch_target_ex;

  assign next_pc_fetch = pc_fetch + 32'd4;
  assign ic_req_addr   = pc_fetch;
  assign ic_req_valid  = (!fetch_active_q && !if_buf_valid_q && !flush_global);
  assign ic_req_fire   = ic_req_valid && ic_req_ready;

  assign if_buf_take   = if_buf_valid_q && !stall_pipeline;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      pc_fetch        <= RESET_PC;
      fetch_active_q  <= 1'b0;
      fetch_addr_q    <= RESET_PC;
      drop_resp_q     <= 1'b0;
      if_buf_valid_q  <= 1'b0;
      if_buf_pc_q     <= '0;
      if_buf_instr_q  <= '0;
    end else begin
      if (ic_req_fire) begin
        fetch_active_q <= 1'b1;
        fetch_addr_q   <= pc_fetch;
        pc_fetch       <= next_pc_fetch;
      end

      if (ic_resp_valid) begin
        if (drop_resp_q) begin
          drop_resp_q    <= 1'b0;
          fetch_active_q <= 1'b0;
        end else begin
          fetch_active_q <= 1'b0;
          if_buf_valid_q <= 1'b1;
          if_buf_pc_q    <= fetch_addr_q;
          if_buf_instr_q <= ic_resp_error ? 32'h00000013 /*NOP*/ : ic_resp_data;
        end
      end

      if (if_buf_take)
        if_buf_valid_q <= 1'b0;

      if (branch_taken_ex) begin
        if_buf_valid_q <= 1'b0;
        pc_fetch       <= branch_target_ex;
        if (fetch_active_q)
          drop_resp_q <= 1'b1;
        fetch_active_q <= 1'b0;
      end
    end
  end

  // ---------------------------------------------------------------------------
  // ID decode
  // ---------------------------------------------------------------------------
  logic [31:0] if_instr, if_pc;
  logic        if_valid;
  assign if_instr = if_buf_instr_q;
  assign if_pc    = if_buf_pc_q;
  assign if_valid = if_buf_valid_q;

  assign if_rs1_idx = if_instr[19:15];
  assign if_rs2_idx = if_instr[24:20];
  assign if_rd_idx  = if_instr[11:7];

  // immediate helpers
  function automatic logic [31:0] imm_i(input logic [31:0] instr);
    imm_i = {{20{instr[31]}}, instr[31:20]};
  endfunction
  function automatic logic [31:0] imm_s(input logic [31:0] instr);
    imm_s = {{20{instr[31]}}, instr[31:25], instr[11:7]};
  endfunction
  function automatic logic [31:0] imm_b(input logic [31:0] instr);
    imm_b = {{19{instr[31]}}, instr[31], instr[7], instr[30:25], instr[11:8], 1'b0};
  endfunction
  function automatic logic [31:0] imm_u(input logic [31:0] instr);
    imm_u = {instr[31:12], 12'b0};
  endfunction
  function automatic logic [31:0] imm_j(input logic [31:0] instr);
    imm_j = {{11{instr[31]}}, instr[31], instr[19:12], instr[20], instr[30:21], 1'b0};
  endfunction

  // decode signals
  idex_t idex_d, idex_q;
  logic uses_rs1, uses_rs2;

  always_comb begin
    idex_d           = '0;
    idex_d.valid     = if_valid;
    idex_d.instr     = if_instr;
    idex_d.pc        = if_pc;
    idex_d.rs1       = if_rs1_idx;
    idex_d.rs2       = if_rs2_idx;
    idex_d.rd        = if_rd_idx;
    idex_d.rs1_val   = rs1_rdata;
    idex_d.rs2_val   = rs2_rdata;
    idex_d.alu_op    = ALU_ADD;
    idex_d.src_a_sel = SRC_A_RS1;
    idex_d.src_b_sel = SRC_B_RS2;
    idex_d.mem_size  = 3'b010;
    idex_d.mem_signed= 1'b0;
    idex_d.branch_type = BR_NONE;

    uses_rs1 = 1'b0;
    uses_rs2 = 1'b0;

    unique case (if_instr[6:0])
      7'b0110111: begin // LUI
        idex_d.imm        = imm_u(if_instr);
        idex_d.src_a_sel  = SRC_A_ZERO;
        idex_d.src_b_sel  = SRC_B_IMM;
        idex_d.alu_op     = ALU_ADD;
        idex_d.reg_write  = 1'b1;
      end
      7'b0010111: begin // AUIPC
        idex_d.imm        = imm_u(if_instr);
        idex_d.src_a_sel  = SRC_A_PC;
        idex_d.src_b_sel  = SRC_B_IMM;
        idex_d.alu_op     = ALU_ADD;
        idex_d.reg_write  = 1'b1;
      end
      7'b1101111: begin // JAL
        idex_d.imm        = imm_j(if_instr);
        idex_d.jump       = 1'b1;
        idex_d.reg_write  = 1'b1;
        idex_d.wb_sel_pc4 = 1'b1;
      end
      7'b1100111: begin // JALR
        idex_d.imm        = imm_i(if_instr);
        idex_d.jump       = 1'b1;
        idex_d.jalr       = 1'b1;
        idex_d.reg_write  = 1'b1;
        idex_d.wb_sel_pc4 = 1'b1;
        uses_rs1          = 1'b1;
        idex_d.src_a_sel  = SRC_A_RS1;
        idex_d.src_b_sel  = SRC_B_IMM;
        idex_d.alu_op     = ALU_ADD;
      end
      7'b1100011: begin // Branches
        idex_d.imm        = imm_b(if_instr);
        idex_d.branch_en  = 1'b1;
        uses_rs1          = 1'b1;
        uses_rs2          = 1'b1;
        unique case (if_instr[14:12])
          3'b000: idex_d.branch_type = BR_EQ;
          3'b001: idex_d.branch_type = BR_NE;
          3'b100: idex_d.branch_type = BR_LT;
          3'b101: idex_d.branch_type = BR_GE;
          3'b110: idex_d.branch_type = BR_LTU;
          3'b111: idex_d.branch_type = BR_GEU;
          default: idex_d.branch_type = BR_NONE;
        endcase
      end
      7'b0000011: begin // LOAD
        idex_d.imm        = imm_i(if_instr);
        idex_d.mem_read   = 1'b1;
        idex_d.mem_signed = (if_instr[14:12] != 3'b100) && (if_instr[14:12] != 3'b101);
        idex_d.mem_size   = {1'b0, if_instr[14:12][1:0]};
        idex_d.reg_write  = 1'b1;
        idex_d.wb_sel_mem = 1'b1;
        idex_d.src_a_sel  = SRC_A_RS1;
        idex_d.src_b_sel  = SRC_B_IMM;
        uses_rs1          = 1'b1;
        idex_d.alu_op     = ALU_ADD;
      end
      7'b0100011: begin // STORE
        idex_d.imm        = imm_s(if_instr);
        idex_d.mem_write  = 1'b1;
        idex_d.mem_size   = {1'b0, if_instr[14:12][1:0]};
        idex_d.mem_signed = 1'b0;
        idex_d.src_a_sel  = SRC_A_RS1;
        idex_d.src_b_sel  = SRC_B_IMM;
        idex_d.alu_op     = ALU_ADD;
        uses_rs1          = 1'b1;
        uses_rs2          = 1'b1;
      end
      7'b0010011: begin // OP-IMM
        idex_d.imm        = imm_i(if_instr);
        idex_d.reg_write  = 1'b1;
        idex_d.src_b_sel  = SRC_B_IMM;
        uses_rs1          = 1'b1;
        unique case (if_instr[14:12])
          3'b000: idex_d.alu_op = ALU_ADD;   // ADDI
          3'b010: idex_d.alu_op = ALU_SLT;   // SLTI
          3'b011: idex_d.alu_op = ALU_SLTU;  // SLTIU
          3'b100: idex_d.alu_op = ALU_XOR;
          3'b110: idex_d.alu_op = ALU_OR;
          3'b111: idex_d.alu_op = ALU_AND;
          3'b001: begin
            idex_d.alu_op    = ALU_SLL;
            idex_d.imm[4:0]  = if_instr[24:20];
          end
          3'b101: begin
            idex_d.imm[4:0]  = if_instr[24:20];
            idex_d.alu_op    = if_instr[30] ? ALU_SRA : ALU_SRL;
          end
          default: idex_d.alu_op = ALU_ADD;
        endcase
      end
      7'b0110011: begin // OP
        idex_d.reg_write  = 1'b1;
        uses_rs1          = 1'b1;
        uses_rs2          = 1'b1;
        unique case ({if_instr[30], if_instr[14:12]})
          4'b0000: idex_d.alu_op = ALU_ADD;
          4'b1000: idex_d.alu_op = ALU_SUB;
          4'b0001: idex_d.alu_op = ALU_SLL;
          4'b0010: idex_d.alu_op = ALU_SLT;
          4'b0011: idex_d.alu_op = ALU_SLTU;
          4'b0100: idex_d.alu_op = ALU_XOR;
          4'b0101: idex_d.alu_op = ALU_SRL;
          4'b1101: idex_d.alu_op = ALU_SRA;
          4'b0110: idex_d.alu_op = ALU_OR;
          4'b0111: idex_d.alu_op = ALU_AND;
          default: idex_d.alu_op = ALU_ADD;
        endcase
      end
      default: begin
        idex_d.valid = 1'b0;
      end
    endcase
  end

  // Hazard detection (load-use)
  logic load_use_hazard;
  assign load_use_hazard = idex_q.valid && idex_q.mem_read && (idex_q.rd != 5'd0) &&
                           ((uses_rs1 && (if_rs1_idx == idex_q.rd)) ||
                            (uses_rs2 && (if_rs2_idx == idex_q.rd)));

  // ---------------------------------------------------------------------------
  // Pipeline registers
  // ---------------------------------------------------------------------------
  logic stall_pipeline;
  logic mem_stage_block;
  logic flush_global;
  assign flush_global = branch_taken_ex;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      idex_q <= '0;
    end else if (branch_taken_ex) begin
      idex_q <= '0;
    end else if (!stall_pipeline) begin
      idex_q <= idex_d;
    end
  end

  // ---------------------------------------------------------------------------
  // Forwarding
  // ---------------------------------------------------------------------------
  memwb_t memwb_q;
  exmem_t exmem_q, ex_stage_out;

  logic [31:0] forward_rs1, forward_rs2;
  logic [31:0] exmem_forward_value;
  assign exmem_forward_value = exmem_q.wb_sel_pc4 ? exmem_q.pc_plus4 : exmem_q.alu_res;

  always_comb begin
    forward_rs1 = idex_q.rs1_val;
    if (exmem_q.valid && exmem_q.reg_write && (exmem_q.rd != 5'd0) && !exmem_q.wb_sel_mem &&
        (exmem_q.rd == idex_q.rs1)) begin
      forward_rs1 = exmem_forward_value;
    end else if (memwb_q.valid && memwb_q.reg_write && (memwb_q.rd != 5'd0) &&
                 (memwb_q.rd == idex_q.rs1)) begin
      forward_rs1 = wb_data;
    end

    forward_rs2 = idex_q.rs2_val;
    if (exmem_q.valid && exmem_q.reg_write && (exmem_q.rd != 5'd0) && !exmem_q.wb_sel_mem &&
        (exmem_q.rd == idex_q.rs2)) begin
      forward_rs2 = exmem_forward_value;
    end else if (memwb_q.valid && memwb_q.reg_write && (memwb_q.rd != 5'd0) &&
                 (memwb_q.rd == idex_q.rs2)) begin
      forward_rs2 = wb_data;
    end
  end

  // ---------------------------------------------------------------------------
  // EX stage
  // ---------------------------------------------------------------------------
  logic [31:0] op_a, op_b, alu_res;
  logic [31:0] branch_target;
  logic        branch_cond;

  always_comb begin
    unique case (idex_q.src_a_sel)
      SRC_A_PC:   op_a = idex_q.pc;
      SRC_A_ZERO: op_a = 32'd0;
      default:    op_a = forward_rs1;
    endcase

    unique case (idex_q.src_b_sel)
      SRC_B_IMM:  op_b = idex_q.imm;
      SRC_B_FOUR: op_b = 32'd4;
      default:    op_b = forward_rs2;
    endcase

    unique case (idex_q.alu_op)
      ALU_ADD:  alu_res = op_a + op_b;
      ALU_SUB:  alu_res = op_a - op_b;
      ALU_XOR:  alu_res = op_a ^ op_b;
      ALU_OR:   alu_res = op_a | op_b;
      ALU_AND:  alu_res = op_a & op_b;
      ALU_SLL:  alu_res = op_a << op_b[4:0];
      ALU_SRL:  alu_res = op_a >> op_b[4:0];
      ALU_SRA:  alu_res = $signed(op_a) >>> op_b[4:0];
      ALU_SLT:  alu_res = $signed(op_a) < $signed(op_b);
      ALU_SLTU: alu_res = op_a < op_b;
      ALU_PASS_B: alu_res = op_b;
      default:  alu_res = op_a + op_b;
    endcase
  end

  always_comb begin
    branch_cond = 1'b0;
    unique case (idex_q.branch_type)
      BR_EQ:  branch_cond = (forward_rs1 == forward_rs2);
      BR_NE:  branch_cond = (forward_rs1 != forward_rs2);
      BR_LT:  branch_cond = ($signed(forward_rs1) < $signed(forward_rs2));
      BR_GE:  branch_cond = ($signed(forward_rs1) >= $signed(forward_rs2));
      BR_LTU: branch_cond = (forward_rs1 < forward_rs2);
      BR_GEU: branch_cond = (forward_rs1 >= forward_rs2);
      default: branch_cond = 1'b0;
    endcase
  end

  assign branch_target = idex_q.jump ? (idex_q.jalr ? ((forward_rs1 + idex_q.imm) & ~32'd1)
                                                   : (idex_q.pc + idex_q.imm))
                                     : (idex_q.pc + idex_q.imm);
  assign branch_taken_ex = (idex_q.valid && (idex_q.jump || (idex_q.branch_en && branch_cond)));
  assign branch_target_ex = branch_target;
  assign perf_branch_flush = branch_taken_ex;

  // EX stage outputs to MEM
  always_comb begin
    ex_stage_out               = '0;
    ex_stage_out.valid         = idex_q.valid;
    ex_stage_out.pc            = idex_q.pc;
    ex_stage_out.pc_plus4      = idex_q.pc + 32'd4;
    ex_stage_out.alu_res       = alu_res;
    ex_stage_out.store_val     = forward_rs2;
    ex_stage_out.rd            = idex_q.rd;
    ex_stage_out.reg_write     = idex_q.reg_write;
    ex_stage_out.wb_sel_pc4    = idex_q.wb_sel_pc4;
    ex_stage_out.wb_sel_mem    = idex_q.wb_sel_mem;
    ex_stage_out.mem_read      = idex_q.mem_read;
    ex_stage_out.mem_write     = idex_q.mem_write;
    ex_stage_out.mem_size      = idex_q.mem_size;
    ex_stage_out.mem_signed    = idex_q.mem_signed;
    ex_stage_out.addr_low      = alu_res[1:0];
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      exmem_q <= '0;
    end else if (!stall_pipeline) begin
      exmem_q <= ex_stage_out;
    end
  end

  // ---------------------------------------------------------------------------
  // Memory / LSU control
  // ---------------------------------------------------------------------------
  function automatic logic [3:0] wstrb_from_size(input logic [1:0] addr_low,
                                                 input logic [2:0] size);
    case (size)
      3'b000: begin
        case (addr_low)
          2'd0: wstrb_from_size = 4'b0001;
          2'd1: wstrb_from_size = 4'b0010;
          2'd2: wstrb_from_size = 4'b0100;
          default: wstrb_from_size = 4'b1000;
        endcase
      end
      3'b001: begin
        wstrb_from_size = addr_low[1] ? 4'b1100 : 4'b0011;
      end
      default: wstrb_from_size = 4'b1111;
    endcase
  endfunction

  function automatic logic [31:0] load_extend(input logic [31:0] data,
                                              input logic [1:0] addr_low,
                                              input logic [2:0] size,
                                              input logic       sign_ext);
    logic [31:0] shifted;
    shifted = data >> (addr_low * 8);
    case (size)
      3'b000: load_extend = sign_ext ? {{24{shifted[7]}}, shifted[7:0]} : {24'b0, shifted[7:0]};
      3'b001: load_extend = sign_ext ? {{16{shifted[15]}}, shifted[15:0]} : {16'b0, shifted[15:0]};
      default: load_extend = shifted;
    endcase
  endfunction

  logic        lsu_req_valid_q;
  logic        lsu_wait_resp_q;
  logic        lsu_is_load_q;
  logic [2:0]  lsu_size_q;
  logic        lsu_sign_q;
  logic [31:0] lsu_addr_q;
  logic [1:0]  lsu_addr_low_q;
  logic [31:0] lsu_wdata_q;
  logic [3:0]  lsu_wstrb_q;
  logic [31:0] load_data_q;

  assign dc_req_valid = lsu_req_valid_q;
  assign dc_req_write = !lsu_is_load_q;
  assign dc_req_addr  = lsu_addr_q;
  assign dc_req_wdata = lsu_wdata_q;
  assign dc_req_wstrb = lsu_wstrb_q;
  assign dc_req_size  = lsu_size_q;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      lsu_req_valid_q <= 1'b0;
      lsu_wait_resp_q<= 1'b0;
      lsu_is_load_q  <= 1'b0;
      lsu_size_q     <= 3'b010;
      lsu_sign_q     <= 1'b0;
      lsu_addr_q     <= '0;
      lsu_addr_low_q <= 2'b0;
      lsu_wdata_q    <= '0;
      lsu_wstrb_q    <= 4'b0;
      load_data_q    <= '0;
    end else begin
      if (!stall_pipeline) begin
        if (ex_stage_out.valid && (ex_stage_out.mem_read || ex_stage_out.mem_write)) begin
          lsu_req_valid_q <= 1'b1;
          lsu_wait_resp_q<= 1'b0;
          lsu_is_load_q  <= ex_stage_out.mem_read;
          lsu_size_q     <= ex_stage_out.mem_size;
          lsu_sign_q     <= ex_stage_out.mem_signed;
          lsu_addr_q     <= ex_stage_out.alu_res;
          lsu_addr_low_q <= ex_stage_out.addr_low;
          lsu_wdata_q    <= ex_stage_out.store_val;
          lsu_wstrb_q    <= wstrb_from_size(ex_stage_out.addr_low, ex_stage_out.mem_size);
        end else begin
          lsu_req_valid_q <= 1'b0;
          lsu_wait_resp_q<= 1'b0;
          lsu_is_load_q  <= 1'b0;
        end
      end else begin
        if (lsu_req_valid_q && dc_req_ready) begin
          lsu_req_valid_q <= 1'b0;
          lsu_wait_resp_q<= 1'b1;
        end else if (lsu_wait_resp_q && dc_resp_valid) begin
          lsu_wait_resp_q<= 1'b0;
          if (lsu_is_load_q)
            load_data_q <= load_extend(dc_resp_error ? 32'h0 : dc_resp_rdata,
                                       lsu_addr_low_q, lsu_size_q, lsu_sign_q);
        end
      end
    end
  end

  assign mem_stage_block = lsu_req_valid_q || lsu_wait_resp_q;

  assign stall_pipeline = load_use_hazard || mem_stage_block;
  assign perf_mem_stall = mem_stage_block;

  // ---------------------------------------------------------------------------
  // MEM -> WB stage
  // ---------------------------------------------------------------------------
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      memwb_q <= '0;
    end else if (!stall_pipeline) begin
      memwb_q.valid      <= exmem_q.valid;
      memwb_q.rd         <= exmem_q.rd;
      memwb_q.reg_write  <= exmem_q.reg_write;
      memwb_q.wb_sel_pc4 <= exmem_q.wb_sel_pc4;
      memwb_q.wb_sel_mem <= exmem_q.wb_sel_mem;
      memwb_q.alu_res    <= exmem_q.alu_res;
      memwb_q.pc_plus4   <= exmem_q.pc_plus4;
      memwb_q.mem_data   <= (exmem_q.wb_sel_mem) ? load_data_q : 32'd0;
    end
  end

  // ---------------------------------------------------------------------------
  // Writeback / perf
  // ---------------------------------------------------------------------------
  always_comb begin
    wb_en   = memwb_q.valid && memwb_q.reg_write;
    wb_rd   = memwb_q.rd;
    unique case (1'b1)
      memwb_q.wb_sel_pc4: wb_data = memwb_q.pc_plus4;
      memwb_q.wb_sel_mem: wb_data = memwb_q.mem_data;
      default:            wb_data = memwb_q.alu_res;
    endcase
  end

  assign perf_instret = memwb_q.valid;
  assign perf_if_stall = (!if_buf_valid_q && !fetch_active_q);

endmodule
