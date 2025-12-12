# Integrated SoC with Pipelined Core, Cache Hierarchy, and Memory Controller

This repository contains a fully synthesizable RV32I System-on-Chip featuring a 5-stage pipelined CPU, split L1 caches, a unified L2 cache with inclusive coherence, shared interconnect, configurable memory controller, performance monitoring/MMIO, and accompanying software workloads plus tooling for simulation, cache sweeps, and Vivado synthesis.

## Repository Layout
```
rtl/        - synthesizable SystemVerilog RTL (soc_top, cpu, caches, memory, perf)
tb/         - SystemVerilog testbench and directed tests
sw/         - RISC-V software (startup, runtime, workloads) + Makefile
scripts/    - automation (simulation, sweeps, Vivado)
tools/      - utilities such as binary-to-mem converter
docs/       - architecture, performance guide, changelog
```

## Quick Start
1. **Build software** (requires `riscv32-unknown-elf-gcc` toolchain):
   ```bash
   make -C sw
   ```
   Produces `sw/build/program.mem` for simulation and synthesis initialization.
2. **Run simulation** (requires `iverilog` + `vvp` or `verilator`):
   ```bash
   ./scripts/run_sim.sh --mem sw/build/program.mem
   ```
   Prints program output, MMIO status, and performance counters at end.
3. **Cache sweep**:
   ```bash
   python scripts/run_sweep.py --config scripts/configs/default.json
   ```
   Sweeps cache/L2 configurations and summarizes hit/miss/cycle data.
4. **Vivado synthesis**:
   ```bash
   vivado -mode batch -source scripts/vivado_synth.tcl
   ```

Detailed instructions, assumptions, and configuration options live in `docs/ARCHITECTURE.md` and `docs/PERFORMANCE.md`.

## Requirements
- RISC-V GCC/newlib toolchain for RV32I (`riscv32-unknown-elf-*`).
- Python 3.8+ (for scripts + bin2mem conversion).
- `iverilog` or `verilator` for simulation; Vivado 2020.2+ for synthesis.

## Status
Initial RTL + verification environment is being built in phases:
1. Define architecture + interfaces (complete).
2. Bring-up CPU + minimal caches/memory (in progress).
3. Integrate coherence, performance monitoring, documentation, and automation (pending).

Follow the CHANGELOG for incremental updates.
