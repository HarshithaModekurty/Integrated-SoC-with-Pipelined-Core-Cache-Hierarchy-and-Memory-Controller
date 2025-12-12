# Integrated SoC Architecture

## High-Level Goals
- Provide a synthesizable RV32I-compatible 5-stage pipeline core with hazard detection and simple branch predictor.
- Feature a two-level cache hierarchy (split L1 I/D + unified L2) with inclusive policy and simplified coherence between L1s via L2 directory bits.
- Implement a shared interconnect for cache miss traffic and MMIO, plus a DDR-like memory controller with configurable latency/bandwidth.
- Collect performance metrics (counters for cache hits/misses, stall cycles, arbitration) accessible via MMIO and printed by the testbench.
- Deliver tooling for software build, configuration sweeps, simulation, and Vivado synthesis.

## Block Diagram (conceptual)
```
          +-------------------------------+
          |           soc_top             |
          |                               |
          |  +-----------+   +----------+ |
   I$ --> |  |           |   |          | | <-- D$
   miss   |  |  inter-   |   |  L2      | |   miss/writeback
requests  |  |  connect  |<->|  cache   | |<-> line req/resp
          |  +-----------+   +----------+ |        |
          |           ^ buses             |        v
          |           |                   |   +---------+
          |     +-----------+             |   |  mem    |
          |     | perfmon & |<------MMIO--|   | control |
          |     |   MMIO    |             |   +---------+
          |                               |
          +-------------------------------+
```

## CPU Core
- RV32I subset: ADD/SUB, shifts, logical ops, SLT/SLTU, load/store, branches (BEQ/BNE/BLT/BGE/BLTU/BGEU), JAL/JALR, LUI, AUIPC.
- Pipeline: IF, ID, EX, MEM, WB.
- Hazard handling: forwarding from EX/MEM/WB to ID/EX; stall for load-use; flush on taken branches.
- Memory interface: separate instruction fetch interface (read-only) and data interface supporting load/store requests to L1 caches.
- MMIO mapping: addresses >= 0x8000_0000 are routed to perf/printf registers via D$ miss path.

## Cache Hierarchy
### L1 Instruction Cache
- Set-associative (param: size, line bytes, ways). Default 2-way, 4KB, 32B line.
- Read-only; on miss issues burst read to L2 via interconnect.
- Tracks valid/tag/state bits. For coherence, receives invalidations from L2 when a shared line written by D$ or evicted.

### L1 Data Cache
- Set-associative with parameters matching I$ but independent.
- Write-back + write-allocate policy; maintains dirty bit per line.
- Supports load/store operations, handles writebacks to L2. Aligns word stores via byte enables.
- Coherence: if L2 indicates line also present in I$, stores trigger invalidate to I$ to handle self-modifying code.

### L2 Unified Cache
- Configurable size/line/ways (default 16KB 4-way 32B line); inclusive of L1s.
- Maintains directory bits `present_i`, `present_d` to track L1 residency.
- On line eviction: sends invalidate to corresponding L1(s) and waits for ack before replacement.
- Write-back to memory controller via burst interface.
- Handles fill requests from interconnect and arbitrates between I$/D$ clients (requests are serialized via interconnect but L2 can queue two outstanding fills to memory controller).

## Interconnect & Arbitration
- Shared request/response channel connecting masters (I$, D$) to slaves (L2, MMIO registers). Implemented as a lightweight crossbar with round-robin grant.
- Bus transactions defined in `common_defs.sv` with structs for request (address, command, size, data) and response.
- Valid/ready handshake for both request and data channels to support back-pressure.

## Memory Controller
- Backing store implemented as on-chip BRAM-style array sized for 1 MB by default (parameterizable). In synthesis, infers block RAM.
- Interface: accepts burst line reads/writes from L2. Configurable latency: `READ_DELAY`, `WRITE_DELAY`, `MAX_OUTSTANDING`.
- For simulation, loads `.mem` file via `$readmemh` for program/data image. Provides MMIO region for DONE register & counters base at `0x8000_0000`.

## MMIO + Performance Monitoring
- `perfmon` module aggregates counters (cycles, instructions retired, I$/D$/L2 hits/misses, stall reasons, arbitration stats, memory transactions, average latency estimation).
- `mmio` module decodes addresses in 0x8000_0000 region and provides register access to counters plus a `DONE` register and UART-style byte output register for printf.

## Software Stack
- Toolchain assumes RISC-V GCC (`riscv32-unknown-elf-gcc`). Makefile builds `main.elf`, `main.bin`, converts to `.mem` via `tools/bin2mem.py` for simulation.
- `main.c` implements blocked matrix transpose to stress caches + writes checksum to MMIO register.
- Startup sets stack, zeroes BSS, jumps to `main`, writes DONE when complete.
- Linker script places `.text` at 0x0000_0000, `.data` at 0x0001_0000 region.

## Verification Strategy
- Testbench (`tb/tb_soc.sv`): drives clock/reset, instantiates `soc_top`, loads memory image, monitors MMIO DONE, prints final counters.
- Directed CPU unit tests: simple instruction words executed before main program via ROM table; ensures hazards/resolution.
- Assertions: ensure bus handshake correctness, invalidation acknowledgment, no simultaneous grants, and memory controller outstanding count within limit.

## Parameterization
All tunable parameters live in `rtl/common_defs.sv`, including:
- CPU options (reset vector, pipeline depth constants).
- Cache geometry: `L1I_BYTES`, `L1D_BYTES`, `L2_BYTES`, `LINE_BYTES`, `L1_ASSOC`, `L2_ASSOC`.
- Memory controller latencies, outstanding depth.
- Sweep script reads JSON/YAML-style config or environment variables to override plus generates per-run config header.

## Coherence Policy Summary
- Inclusive L2 ensures any line present in L1 exists in L2.
- L2 directory bits track I$/D$ presence. When D$ writes a line (store hit or writeback), it notifies L2; if `present_i` is set, an invalidate is sent to I$ for that line.
- On L2 eviction of a line with `present_i`/`present_d`, corresponding invalidates are broadcast. L1s ack invalidation before L2 reuses the line slot.
- Protocol resembles MSI subset: states {Invalid, Shared(Clean), Modified}. L1D holds Modified when dirty; upon eviction sends writeback to L2, which transitions to Modified until memory commit.
- Limitations: single core only; no speculative invalidations beyond I$/D$ pair; no support for external DMA or multi-core.

## Memory Map
- `0x0000_0000 - 0x0000_FFFF`: Boot/program ROM (from `.mem`).
- `0x0001_0000 - 0x000F_FFFF`: Main memory (through caches).
- `0x8000_0000`: Performance monitor registers block (cycle count at offset 0x00, more counters following).
- `0x8000_0100`: UART TX register (writing ASCII prints via testbench).
- `0x8000_01FC`: DONE register (write 0xDEADBEEF to signal completion; data field also used as checksum result stored by program).

## Development Flow
1. Edit parameters in `rtl/common_defs.sv`.
2. Build software: `make -C sw`. Produces `build/program.mem`.
3. Run simulation: `scripts/run_sim.sh` uses `iverilog` (or `verilator` if chosen) to compile + run `tb_soc` with `program.mem`.
4. Sweep caches: `python scripts/run_sweep.py --configs configs/default.json` (script internally overrides parameters via defines).
5. Synthesize: `vivado -mode batch -source scripts/vivado_synth.tcl` (Vivado 2020.2+).

## Next Steps
- Implement RTL per module spec; ensure cohesive parameter usage.
- Flesh out documentation (README, PERFORMANCE) with instructions after RTL verified.
