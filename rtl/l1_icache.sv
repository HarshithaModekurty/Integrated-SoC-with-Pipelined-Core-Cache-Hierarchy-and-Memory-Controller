`timescale 1ns/1ps

module l1_icache #(
  parameter int unsigned XLEN        = common_defs::XLEN,
  parameter int unsigned CACHE_BYTES = common_defs::L1I_BYTES,
  parameter int unsigned LINE_BYTES  = common_defs::LINE_BYTES,
  parameter int unsigned ASSOC       = common_defs::L1_ASSOC
)(
  input  logic                   clk,
  input  logic                   rst_n,

  // CPU side
  input  logic                   req_valid,
  output logic                   req_ready,
  input  logic [XLEN-1:0]        req_addr,
  output logic                   resp_valid,
  output logic [31:0]            resp_data,
  output logic                   resp_err,

  // L2 bus side
  output common_defs::bus_req_t  bus_req,
  input  logic                   bus_req_ready,
  input  common_defs::bus_resp_t bus_resp,

  // Invalidation from L2
  input  common_defs::inv_req_t  inv_req,
  output common_defs::inv_resp_t inv_resp,

  // Perf events
  output logic                   perf_hit_pulse,
  output logic                   perf_miss_pulse
);
  import common_defs::*;

  localparam int unsigned LINE_BITS   = LINE_BYTES * 8;
  localparam int unsigned NUM_LINES   = CACHE_BYTES / LINE_BYTES;
  localparam int unsigned NUM_SETS    = NUM_LINES / ASSOC;
  localparam int unsigned INDEX_BITS  = (NUM_SETS <= 1) ? 1 : clog2(NUM_SETS);
  localparam int unsigned OFFSET_BITS = clog2(LINE_BYTES);
  localparam int unsigned TAG_BITS    = XLEN - INDEX_BITS - OFFSET_BITS;
  localparam int unsigned PTR_BITS    = (ASSOC <= 1) ? 1 : clog2(ASSOC);
  localparam int unsigned WAY_BITS    = (ASSOC <= 1) ? 1 : clog2(ASSOC);

  typedef struct packed {
    logic [TAG_BITS-1:0] tag;
    logic                valid;
  } tag_t;

  tag_t tag_array   [ASSOC-1:0][NUM_SETS-1:0];
  logic [LINE_BITS-1:0] data_array [ASSOC-1:0][NUM_SETS-1:0];
  logic [PTR_BITS-1:0]  repl_ptr   [NUM_SETS-1:0];

  typedef enum logic [1:0] {S_IDLE, S_MISS_REQ, S_MISS_WAIT} state_e;
  state_e state_q, state_d;

  logic [XLEN-1:0] req_addr_q;
  logic [INDEX_BITS-1:0] req_index;
  logic [TAG_BITS-1:0]   req_tag;
  logic [OFFSET_BITS-1:0] req_offset;
  logic [2:0]            req_word_idx;

  logic [ASSOC-1:0] way_hit;
  logic hit, miss;
  logic [WAY_BITS-1:0] hit_way;

  logic [LINE_BITS-1:0] line_data;
  logic [31:0]          word_data;

  logic [WAY_BITS-1:0] victim_way_q;
  logic [WAY_BITS-1:0] victim_way_sel;
  logic [INDEX_BITS-1:0] miss_index_q;
  logic [TAG_BITS-1:0]   miss_tag_q;
  logic [OFFSET_BITS-1:0] miss_offset_q;

  // CPU request handling
  assign req_ready = (state_q == S_IDLE);
  logic req_fire = req_valid && req_ready;

  assign req_index = req_addr[OFFSET_BITS + INDEX_BITS - 1 -: INDEX_BITS];
  assign req_tag   = req_addr[XLEN-1 -: TAG_BITS];
  assign req_offset= req_addr[OFFSET_BITS-1:0];
  assign req_word_idx = req_offset[OFFSET_BITS-1:2];

  // Tag match
  genvar w;
  generate
    for (w = 0; w < ASSOC; w = w + 1) begin : gen_hit
      assign way_hit[w] = tag_array[w][req_index].valid && (tag_array[w][req_index].tag == req_tag);
    end
  endgenerate
  assign hit  = |way_hit;
  assign miss = req_fire && !hit;

  always_comb begin
    hit_way = '0;
    for (int ww = 0; ww < ASSOC; ww++) begin
      if (way_hit[ww]) hit_way = ww[WAY_BITS-1:0];
    end
  end

  always_comb begin
    line_data = data_array[hit_way][req_index];
    word_data = line_data >> (req_word_idx * 32);
  end

  assign perf_hit_pulse  = req_fire && hit;
  assign perf_miss_pulse = req_fire && !hit;

  // Response registers
  logic resp_valid_q;
  logic [31:0] resp_data_q;
  logic        resp_err_q;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      resp_valid_q <= 1'b0;
      resp_data_q  <= 32'b0;
      resp_err_q   <= 1'b0;
    end else begin
      resp_valid_q <= 1'b0;
      if (req_fire && hit) begin
        resp_valid_q <= 1'b1;
        resp_data_q  <= word_data;
        resp_err_q   <= 1'b0;
      end else if (state_q == S_MISS_WAIT && bus_resp.valid) begin
        resp_valid_q <= 1'b1;
        resp_data_q  <= (bus_resp.rdata_line >> (miss_offset_q[OFFSET_BITS-1:2] * 32));
        resp_err_q   <= bus_resp.err;
      end
    end
  end

  assign resp_valid = resp_valid_q;
  assign resp_data  = resp_data_q;
  assign resp_err   = resp_err_q;

  // Miss tracking
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      victim_way_q   <= '0;
      miss_index_q   <= '0;
      miss_tag_q     <= '0;
      miss_offset_q  <= '0;
    end else if (req_fire && !hit) begin
      miss_index_q   <= req_index;
      miss_tag_q     <= req_tag;
      miss_offset_q  <= req_offset;
      victim_way_q   <= victim_way_sel;
    end else if (state_q == S_MISS_WAIT && bus_resp.valid) begin
      repl_ptr[miss_index_q] <= repl_ptr[miss_index_q] + 1'b1;
    end
  end

  always_comb begin
    victim_way_sel = repl_ptr[req_index];
    for (int ww = 0; ww < ASSOC; ww++) begin
      if (!tag_array[ww][req_index].valid)
        victim_way_sel = ww[WAY_BITS-1:0];
    end
  end

  // FSM
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q <= S_IDLE;
    end else begin
      state_q <= state_d;
    end
  end

  always_comb begin
    state_d        = state_q;
    bus_req        = '0;
    case (state_q)
      S_IDLE: begin
        if (req_fire && !hit)
          state_d = S_MISS_REQ;
      end
      S_MISS_REQ: begin
        bus_req.valid     = 1'b1;
        bus_req.cmd       = BUS_CMD_READ;
        bus_req.addr      = {miss_tag_q, miss_index_q, {OFFSET_BITS{1'b0}}};
        bus_req.is_line   = 1'b1;
        bus_req.is_icache = 1'b1;
        bus_req.size      = 3'b010;
        bus_req.uncached  = 1'b0;
        if (bus_req_ready)
          state_d = S_MISS_WAIT;
      end
      S_MISS_WAIT: begin
        if (bus_resp.valid) begin
          state_d = S_IDLE;
        end
      end
      default: state_d = S_IDLE;
    endcase
  end

  // Fill on miss response
  integer si, wi;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      inv_resp.ready <= 1'b0;
      for (si = 0; si < NUM_SETS; si++) begin
        repl_ptr[si] <= '0;
        for (wi = 0; wi < ASSOC; wi++) begin
          tag_array[wi][si].valid <= 1'b0;
          tag_array[wi][si].tag   <= '0;
          data_array[wi][si]      <= '0;
        end
      end
    end else begin
      inv_resp.ready <= 1'b0;
      if (state_q == S_MISS_WAIT && bus_resp.valid && !bus_resp.err) begin
        data_array[victim_way_q][miss_index_q] <= bus_resp.rdata_line;
        tag_array[victim_way_q][miss_index_q].tag   <= miss_tag_q;
        tag_array[victim_way_q][miss_index_q].valid <= 1'b1;
      end
      if (inv_req.valid) begin
        logic [INDEX_BITS-1:0] inv_index;
        logic [TAG_BITS-1:0]   inv_tag;
        inv_index = inv_req.addr[OFFSET_BITS + INDEX_BITS - 1 -: INDEX_BITS];
        inv_tag   = inv_req.addr[XLEN-1 -: TAG_BITS];
        for (int ww = 0; ww < ASSOC; ww++) begin
          if (tag_array[ww][inv_index].valid && tag_array[ww][inv_index].tag == inv_tag)
            tag_array[ww][inv_index].valid <= 1'b0;
        end
        inv_resp.ready <= 1'b1;
      end
    end
  end

endmodule
