package common_defs;

  // ---------------------------------------------------------------------------
  // Global Parameters (override via defparam or package import if needed)
  // ---------------------------------------------------------------------------
  parameter int unsigned XLEN             = 32;
  parameter int unsigned RESET_PC         = 'h0000_0000;

  // Cache geometry defaults (all bytes)
  parameter int unsigned L1I_BYTES        = 4*1024;
  parameter int unsigned L1D_BYTES        = 4*1024;
  parameter int unsigned L2_BYTES         = 16*1024;
  parameter int unsigned LINE_BYTES       = 32;
  parameter int unsigned L1_ASSOC         = 2;
  parameter int unsigned L2_ASSOC         = 4;

  // Memory controller parameters
  parameter int unsigned MEM_BYTES        = 1*1024*1024;
  parameter int unsigned READ_DELAY       = 20;
  parameter int unsigned WRITE_DELAY      = 8;
  parameter int unsigned MAX_OUTSTANDING  = 4;

  // Performance counter address map offsets (relative to 0x8000_0000)
  parameter logic [XLEN-1:0] PERF_BASE    = 32'h8000_0000;
  parameter logic [XLEN-1:0] UART_BASE    = 32'h8000_0100;
  parameter logic [XLEN-1:0] DONE_ADDR    = 32'h8000_01FC;

  // ---------------------------------------------------------------------------
  // Derived values / helper macros
  // ---------------------------------------------------------------------------
  function automatic int clog2;
    input int unsigned val;
    int unsigned tmp;
    begin
      tmp = val-1;
      for (clog2 = 0; tmp > 0; clog2 = clog2 + 1) begin
        tmp = tmp >> 1;
      end
    end
  endfunction

  parameter int unsigned LINE_BITS        = LINE_BYTES * 8;
  parameter int unsigned XLEN_BYTES       = XLEN / 8;

  typedef enum logic [1:0] {
    BUS_CMD_READ  = 2'b00,
    BUS_CMD_WRITE = 2'b01,
    BUS_CMD_INV   = 2'b10
  } bus_cmd_e;

  typedef struct packed {
    logic                  valid;
    bus_cmd_e              cmd;
    logic [XLEN-1:0]       addr;
    logic [LINE_BITS-1:0]  wdata_line;  // burst data for fills/writebacks
    logic [XLEN-1:0]       wdata_word;  // used for MMIO word stores
    logic [XLEN/8-1:0]     wstrb;
    logic                  is_line;     // 1 for cache line transfer, 0 for single word
    logic [2:0]            size;        // byte/half/word access size for uncached ops
    logic                  uncached;    // bypass caches / go to MMIO
    logic                  is_icache;   // identifies source for directory tracking
  } bus_req_t;

  typedef struct packed {
    logic                  valid;
    logic                  err;
    logic [XLEN-1:0]       addr;
    logic [LINE_BITS-1:0]  rdata_line;
    logic [XLEN-1:0]       rdata_word;
  } bus_resp_t;

  typedef struct packed {
    logic                  valid;
    logic [XLEN-1:0]       addr;
    logic [LINE_BITS-1:0]  data;
    logic                  is_instr;    // tracks whether line resides in I$
    logic                  is_data;     // tracks whether line resides in D$
    logic                  dirty;
  } l2_dir_event_t;

  typedef struct packed {
    logic                  valid;
    logic [XLEN-1:0]       addr;
  } inv_req_t;

  typedef struct packed {
    logic                  ready;
  } inv_resp_t;

  typedef struct packed {
    logic                  valid;
    logic                  write;
    logic [XLEN/8-1:0]     wstrb;
    logic [XLEN-1:0]       addr;
    logic [XLEN-1:0]       data;
    logic [2:0]            size;
  } mmio_req_t;

  typedef struct packed {
    logic                  valid;
    logic                  err;
    logic [XLEN-1:0]       data;
  } mmio_resp_t;

  // ---------------------------------------------------------------------------
  // Utility structs for performance counters
  // ---------------------------------------------------------------------------
  typedef struct packed {
    logic [63:0] cycles;
    logic [63:0] instret;
    logic [31:0] stall_if;
    logic [31:0] stall_mem;
    logic [31:0] l1i_hit;
    logic [31:0] l1i_miss;
    logic [31:0] l1d_hit;
    logic [31:0] l1d_miss;
    logic [31:0] l2_hit;
    logic [31:0] l2_miss;
    logic [31:0] mem_rd;
    logic [31:0] mem_wr;
    logic [31:0] arb_ic;
    logic [31:0] arb_dc;
  } perf_counts_t;

endpackage : common_defs
