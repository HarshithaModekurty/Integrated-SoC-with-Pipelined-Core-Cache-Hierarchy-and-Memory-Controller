# Performance Guide

This document explains the performance counters and analysis flow for the Integrated SoC.

## Counters (MMIO at 0x8000_0000)
Offset | Name | Description
------ | ---- | -----------
0x00   | `cycle_lo/hi` | 64-bit cycle counter.
0x08   | `instret_lo/hi` | 64-bit retired instruction count.
0x10   | `stall_if` | Cycles stalled due to instruction fetch (I$ miss or invalidation).
0x14   | `stall_mem` | Cycles stalled in MEM stage due to D$ or L2/memory wait.
0x18   | `l1i_hit/miss` | Hit/miss counters for instruction cache.
0x20   | `l1d_hit/miss` | Data cache stats.
0x28   | `l2_hit/miss` | Unified L2 stats.
0x30   | `mem_rd_wr` | Memory controller transactions (read/write).
0x38   | `arb_grants` | Bus arbitration stats per master.
0x40   | `avg_latency` | Estimated average latency (cycles per memory txn).

Additional registers provide UART output, checksum, and DONE flag.

## Collecting Results
1. Run the simulation testbench. The testbench reads all counters when the program writes `0xDEADBEEF` to the DONE register.
2. Summary is printed to console and optionally stored in `out/results_<cfg>.log`.
3. For sweeps, `scripts/run_sweep.py` parses simulation logs, aggregates counters, and emits CSV/markdown tables.

## Derived Metrics
- **CPI**: `cycles / instret`.
- **L1 hit rate**: `hits / (hits + misses)` for I$ and D$ separately.
- **Memory pressure**: `mem_rd + mem_wr` vs theoretical bandwidth (derived from controller parameters).
- **Stall breakdown**: `stall_if` vs `stall_mem` vs implicit (others) to identify bottlenecks.

## Example Interpretation
- High `stall_if` + high I$ misses suggests instruction working set > L1I capacity or poor blocking.
- Frequent L2 misses with large `mem_rd` indicates dataset overflow requiring more memory bandwidth.
- Balanced `arb_grants` indicates fair bus arbitration; skew indicates D$ dominating due to writebacks.

## Updating Parameters
Set environment variables or edit `rtl/common_defs.sv` before running builds. `run_sweep.py` generates temporary overrides via `+define+` arguments to the simulator.

## Future Work
- Hook counters into waveform dumps for per-cycle analysis.
- Add script to normalize metrics vs CPU frequency and memory latency sweeps.
