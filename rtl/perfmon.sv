`timescale 1ns/1ps

module perfmon (
  input  logic                   clk,
  input  logic                   rst_n,

  input  logic                   instret_pulse,
  input  logic                   stall_if_pulse,
  input  logic                   stall_mem_pulse,
  input  logic                   l1i_hit_pulse,
  input  logic                   l1i_miss_pulse,
  input  logic                   l1d_hit_pulse,
  input  logic                   l1d_miss_pulse,
  input  logic                   l2_hit_pulse,
  input  logic                   l2_miss_pulse,
  input  logic                   mem_rd_pulse,
  input  logic                   mem_wr_pulse,
  input  logic                   arb_ic_grant,
  input  logic                   arb_dc_grant,

  output common_defs::perf_counts_t counts
);
  import common_defs::*;

  perf_counts_t counts_q;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      counts_q <= '0;
    end else begin
      counts_q.cycles <= counts_q.cycles + 64'd1;
      if (instret_pulse)
        counts_q.instret <= counts_q.instret + 64'd1;
      if (stall_if_pulse)
        counts_q.stall_if <= counts_q.stall_if + 32'd1;
      if (stall_mem_pulse)
        counts_q.stall_mem <= counts_q.stall_mem + 32'd1;
      if (l1i_hit_pulse)
        counts_q.l1i_hit <= counts_q.l1i_hit + 32'd1;
      if (l1i_miss_pulse)
        counts_q.l1i_miss <= counts_q.l1i_miss + 32'd1;
      if (l1d_hit_pulse)
        counts_q.l1d_hit <= counts_q.l1d_hit + 32'd1;
      if (l1d_miss_pulse)
        counts_q.l1d_miss <= counts_q.l1d_miss + 32'd1;
      if (l2_hit_pulse)
        counts_q.l2_hit <= counts_q.l2_hit + 32'd1;
      if (l2_miss_pulse)
        counts_q.l2_miss <= counts_q.l2_miss + 32'd1;
      if (mem_rd_pulse)
        counts_q.mem_rd <= counts_q.mem_rd + 32'd1;
      if (mem_wr_pulse)
        counts_q.mem_wr <= counts_q.mem_wr + 32'd1;
      if (arb_ic_grant)
        counts_q.arb_ic <= counts_q.arb_ic + 32'd1;
      if (arb_dc_grant)
        counts_q.arb_dc <= counts_q.arb_dc + 32'd1;
    end
  end

  assign counts = counts_q;

endmodule
