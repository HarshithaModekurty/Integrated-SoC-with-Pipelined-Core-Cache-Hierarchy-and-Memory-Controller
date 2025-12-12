`timescale 1ns/1ps

module interconnect (
  input  logic            clk,
  input  logic            rst_n,

  // Master 0: Instruction cache
  input  common_defs::bus_req_t   ic_req,
  output logic                    ic_req_ready,
  output common_defs::bus_resp_t  ic_resp,

  // Master 1: Data cache
  input  common_defs::bus_req_t   dc_req,
  output logic                    dc_req_ready,
  output common_defs::bus_resp_t  dc_resp,

  // Slave: L2 cache
  output common_defs::bus_req_t   l2_req,
  input  logic                    l2_req_ready,
  input  common_defs::bus_resp_t  l2_resp,

  // Slave: MMIO/Perf
  output common_defs::mmio_req_t  mmio_req,
  input  logic                    mmio_req_ready,
  input  common_defs::mmio_resp_t mmio_resp
);

  import common_defs::*;

  typedef enum logic [1:0] {
    MASTER_NONE,
    MASTER_IC,
    MASTER_DC
  } master_sel_e;

  typedef enum logic [1:0] {
    STATE_IDLE,
    STATE_WAIT_L2,
    STATE_WAIT_MMIO
  } state_e;

  state_e      state_q, state_d;
  master_sel_e pending_master_q, pending_master_d;
  logic        rr_next_q, rr_next_d;

  // Default assignments
  bus_req_t l2_req_d;
  mmio_req_t mmio_req_d;
  bus_resp_t ic_resp_d, dc_resp_d;
  logic ic_ready_d, dc_ready_d;

  always_comb begin
    state_d          = state_q;
    pending_master_d = pending_master_q;
    rr_next_d        = rr_next_q;

    l2_req_d         = '0;
    mmio_req_d       = '0;
    ic_resp_d        = '0;
    dc_resp_d        = '0;
    ic_ready_d       = 1'b0;
    dc_ready_d       = 1'b0;

    case (state_q)
      STATE_IDLE: begin
        master_sel_e grant;
        grant = MASTER_NONE;
        if (ic_req.valid && !dc_req.valid)
          grant = MASTER_IC;
        else if (!ic_req.valid && dc_req.valid)
          grant = MASTER_DC;
        else if (ic_req.valid && dc_req.valid)
          grant = (rr_next_q) ? MASTER_DC : MASTER_IC;

        if (grant != MASTER_NONE) begin
          bus_req_t req_sel;
          logic     sel_mmio;
          logic     slave_ready;
          req_sel   = (grant == MASTER_IC) ? ic_req : dc_req;
          sel_mmio  = req_sel.uncached || (req_sel.addr >= PERF_BASE);
          if (sel_mmio) begin
            mmio_req_d.valid = 1'b1;
            mmio_req_d.addr  = req_sel.addr;
            mmio_req_d.write = (req_sel.cmd == BUS_CMD_WRITE);
            mmio_req_d.data  = req_sel.wdata_word;
            mmio_req_d.wstrb = req_sel.wstrb;
            mmio_req_d.size  = req_sel.size;
            slave_ready      = mmio_req_ready;
            if (grant == MASTER_IC)
              ic_ready_d = slave_ready;
            else
              dc_ready_d = slave_ready;
            if (slave_ready) begin
              state_d          = STATE_WAIT_MMIO;
              pending_master_d = grant;
              rr_next_d        = (grant == MASTER_IC);
            end
          end else begin
            l2_req_d         = req_sel;
            slave_ready      = l2_req_ready;
            if (grant == MASTER_IC)
              ic_ready_d = slave_ready;
            else
              dc_ready_d = slave_ready;
            if (slave_ready) begin
              state_d          = STATE_WAIT_L2;
              pending_master_d = grant;
              rr_next_d        = (grant == MASTER_IC);
            end
          end
        end
      end

      STATE_WAIT_L2: begin
        if (l2_resp.valid) begin
          if (pending_master_q == MASTER_IC)
            ic_resp_d = l2_resp;
          else if (pending_master_q == MASTER_DC)
            dc_resp_d = l2_resp;
          state_d = STATE_IDLE;
        end
      end

      STATE_WAIT_MMIO: begin
        if (mmio_resp.valid) begin
          bus_resp_t resp_conv;
          resp_conv           = '0;
          resp_conv.valid     = 1'b1;
          resp_conv.err       = mmio_resp.err;
          resp_conv.rdata_word= mmio_resp.data;
          if (pending_master_q == MASTER_IC)
            ic_resp_d = resp_conv;
          else if (pending_master_q == MASTER_DC)
            dc_resp_d = resp_conv;
          state_d = STATE_IDLE;
        end
      end
      default: state_d = STATE_IDLE;
    endcase
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q          <= STATE_IDLE;
      pending_master_q <= MASTER_NONE;
      rr_next_q        <= 1'b0;
    end else begin
      state_q          <= state_d;
      pending_master_q <= pending_master_d;
      rr_next_q        <= rr_next_d;
    end
  end

  assign l2_req     = l2_req_d;
  assign mmio_req   = mmio_req_d;
  assign ic_resp    = ic_resp_d;
  assign dc_resp    = dc_resp_d;
  assign ic_req_ready = ic_ready_d;
  assign dc_req_ready = dc_ready_d;

endmodule
