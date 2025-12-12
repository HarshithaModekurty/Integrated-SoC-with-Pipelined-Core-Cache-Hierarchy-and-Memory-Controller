`timescale 1ns/1ps

module mem_ctrl #(
  parameter int unsigned XLEN        = common_defs::XLEN,
  parameter int unsigned LINE_BYTES  = common_defs::LINE_BYTES,
  parameter int unsigned MEM_BYTES   = common_defs::MEM_BYTES,
  parameter int unsigned READ_DELAY  = common_defs::READ_DELAY,
  parameter int unsigned WRITE_DELAY = common_defs::WRITE_DELAY,
  parameter int unsigned MAX_OUTSTANDING = common_defs::MAX_OUTSTANDING,
  parameter string       INIT_HEX    = ""
)(
  input  logic                   clk,
  input  logic                   rst_n,

  input  logic                   req_valid,
  output logic                   req_ready,
  input  logic                   req_write,
  input  logic [XLEN-1:0]        req_addr,
  input  logic [LINE_BYTES*8-1:0] req_wdata,

  output logic                   resp_valid,
  output logic                   resp_err,
  output logic [LINE_BYTES*8-1:0] resp_rdata,

  output logic                   perf_mem_rd_pulse,
  output logic                   perf_mem_wr_pulse
);
  import common_defs::*;

  localparam int unsigned LINE_BITS   = LINE_BYTES * 8;
  localparam int unsigned OFFSET_BITS = clog2(LINE_BYTES);
  localparam int unsigned MAX_DELAY   = (READ_DELAY > WRITE_DELAY) ? READ_DELAY : WRITE_DELAY;
  localparam int unsigned DELAY_BITS  = (MAX_DELAY == 0) ? 1 : clog2(MAX_DELAY + 1);
  localparam int unsigned DEPTH_BITS  = clog2(MAX_OUTSTANDING + 1);

  typedef struct packed {
    logic                write;
    logic [XLEN-1:0]     addr;
    logic [LINE_BITS-1:0] data;
    logic [DELAY_BITS-1:0] delay;
    logic                err;
  } entry_t;

  entry_t fifo [MAX_OUTSTANDING-1:0];
  logic [DEPTH_BITS-1:0] head_q, tail_q;
  logic [DEPTH_BITS:0]   count_q;

  logic [7:0] mem_array [0:MEM_BYTES-1];

  initial begin
    if (INIT_HEX != "") begin
      $display("[mem_ctrl] Loading %s", INIT_HEX);
      $readmemh(INIT_HEX, mem_array);
    end
  end

  assign req_ready = (count_q < MAX_OUTSTANDING);
  logic accept_req = req_valid && req_ready;

  logic pop_entry;
  entry_t head_entry;
  assign head_entry = fifo[head_q];

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      head_q <= '0;
      tail_q <= '0;
      count_q<= '0;
      resp_valid <= 1'b0;
      resp_err   <= 1'b0;
      resp_rdata <= '0;
      perf_mem_rd_pulse <= 1'b0;
      perf_mem_wr_pulse <= 1'b0;
    end else begin
      resp_valid        <= 1'b0;
      perf_mem_rd_pulse <= 1'b0;
      perf_mem_wr_pulse <= 1'b0;

      if (accept_req) begin
        fifo[tail_q].write <= req_write;
        fifo[tail_q].addr  <= {req_addr[XLEN-1:OFFSET_BITS], {OFFSET_BITS{1'b0}}};
        fifo[tail_q].data  <= req_wdata;
        fifo[tail_q].delay <= req_write ? logic [DELAY_BITS-1:0]'(WRITE_DELAY)
                                        : logic [DELAY_BITS-1:0]'(READ_DELAY);
        fifo[tail_q].err   <= ({req_addr[XLEN-1:OFFSET_BITS], {OFFSET_BITS{1'b0}}} >= MEM_BYTES);
        tail_q             <= tail_q + 1'b1;
        count_q            <= count_q + 1'b1;
      end

      pop_entry = 1'b0;
      if (count_q != 0) begin
        if (fifo[head_q].delay != 0) begin
          fifo[head_q].delay <= fifo[head_q].delay - 1'b1;
        end else begin
          if (!fifo[head_q].err) begin
            if (fifo[head_q].write) begin
              write_line(fifo[head_q].addr, fifo[head_q].data);
              perf_mem_wr_pulse <= 1'b1;
              resp_err          <= 1'b0;
              resp_valid        <= 1'b1;
              resp_rdata        <= '0;
            end else begin
              resp_rdata        <= read_line(fifo[head_q].addr);
              resp_valid        <= 1'b1;
              resp_err          <= 1'b0;
              perf_mem_rd_pulse <= 1'b1;
            end
          end else begin
            resp_valid <= 1'b1;
            resp_err   <= 1'b1;
            resp_rdata <= '0;
          end
          pop_entry = 1'b1;
        end
      end

      if (pop_entry) begin
        head_q  <= head_q + 1'b1;
        count_q <= count_q - 1'b1;
      end
    end
  end

  function automatic logic [LINE_BITS-1:0] read_line(input logic [XLEN-1:0] addr);
    logic [LINE_BITS-1:0] line;
    line = '0;
    for (int b = 0; b < LINE_BYTES; b++) begin
      if ((addr + b) < MEM_BYTES)
        line[b*8 +: 8] = mem_array[addr + b];
    end
    return line;
  endfunction

  task automatic write_line(input logic [XLEN-1:0] addr,
                            input logic [LINE_BITS-1:0] data);
    for (int b = 0; b < LINE_BYTES; b++) begin
      if ((addr + b) < MEM_BYTES)
        mem_array[addr + b] = data[b*8 +: 8];
    end
  endtask

endmodule
