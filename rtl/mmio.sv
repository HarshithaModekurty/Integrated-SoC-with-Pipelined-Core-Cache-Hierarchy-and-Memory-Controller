`timescale 1ns/1ps

module mmio (
  input  logic                   clk,
  input  logic                   rst_n,

  input  common_defs::mmio_req_t req,
  output logic                   req_ready,
  output common_defs::mmio_resp_t resp,

  input  common_defs::perf_counts_t perf_counts,

  output logic                   uart_valid,
  output logic [7:0]             uart_data,
  output logic                   done_flag,
  output logic [31:0]            done_value
);
  import common_defs::*;

  logic [31:0] read_data_q;
  logic        read_valid_q;
  logic        read_err_q;

  logic [31:0] done_reg_q;
  logic        done_flag_q;

  assign req_ready = 1'b1;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      read_data_q  <= '0;
      read_valid_q <= 1'b0;
      read_err_q   <= 1'b0;
      uart_valid   <= 1'b0;
      uart_data    <= 8'h00;
      done_reg_q   <= 32'h0;
      done_flag_q  <= 1'b0;
    end else begin
      read_valid_q <= 1'b0;
      read_err_q   <= 1'b0;
      uart_valid   <= 1'b0;

      if (req.valid) begin
        logic [31:0] offset;
        offset = req.addr - PERF_BASE;
        if (!req.write) begin
          logic valid_sel;
          logic [31:0] data_sel;
          {valid_sel, data_sel} = decode_read(offset, perf_counts, done_reg_q);
          read_data_q  <= data_sel;
          read_valid_q <= valid_sel;
          read_err_q   <= !valid_sel;
        end else begin
          unique case (req.addr)
            UART_BASE: begin
              uart_valid <= 1'b1;
              uart_data  <= req.data[7:0];
            end
            DONE_ADDR: begin
              done_reg_q  <= req.data;
              done_flag_q <= 1'b1;
            end
            default: begin
              // writes to perf registers ignored
            end
          endcase
        end
      end
    end
  end

  assign resp.valid = read_valid_q;
  assign resp.err   = read_err_q;
  assign resp.data  = read_data_q;

  assign done_flag  = done_flag_q;
  assign done_value = done_reg_q;

  function automatic logic [32:0] decode_read(
    input logic [31:0] offset,
    input perf_counts_t counts,
    input logic [31:0] done_reg
  );
    logic [31:0] data;
    logic        valid;
    valid = 1'b1;
    unique case (offset)
      32'h0000: data = counts.cycles[31:0];
      32'h0004: data = counts.cycles[63:32];
      32'h0008: data = counts.instret[31:0];
      32'h000C: data = counts.instret[63:32];
      32'h0010: data = counts.stall_if;
      32'h0014: data = counts.stall_mem;
      32'h0018: data = counts.l1i_hit;
      32'h001C: data = counts.l1i_miss;
      32'h0020: data = counts.l1d_hit;
      32'h0024: data = counts.l1d_miss;
      32'h0028: data = counts.l2_hit;
      32'h002C: data = counts.l2_miss;
      32'h0030: data = counts.mem_rd;
      32'h0034: data = counts.mem_wr;
      32'h0038: data = counts.arb_ic;
      32'h003C: data = counts.arb_dc;
      32'h01FC: data = done_reg;
      default: begin
        data  = 32'hDEAD_BEEF;
        valid = 1'b0;
      end
    endcase
    return {valid, data};
  endfunction

endmodule
