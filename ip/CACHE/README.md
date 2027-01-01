# Cache IP

This directory contains the active ASIC-oriented cache RTL and its VCS verification environment.

## Configuration

- I-Cache and D-Cache are 4 KiB, two-way set associative caches.
- Each cache has 64 sets and a 32-byte cache line made of eight 32-bit AXI beats.
- I-Cache is read-only and can accept one hit request per cycle after pipeline fill.
- D-Cache uses write-through and no-write-allocate policy with four byte strobes.
- All D-Cache stores go through an eight-entry store buffer. Stores below `POSTED_BYTES` are complete when
  they are accepted (`CPU_REQ_POSTED`) and get no response, so memory must never reject them. `Cache_Top`
  keeps the default of 0: every store waits for its AXI4 response.
- Both CPU-facing interfaces use independent request and response ready-valid handshakes.

## Directory Layout

```text
CACHE/
|-- 00_TESTBED/
|   |-- TESTBED.sv
|   |-- PATTERN.sv
|   `-- makefile
`-- 01_RTL/
    |-- I_Cache.sv
    |-- D_Cache.sv
    |-- Store_Buffer.sv
    |-- Cache_Top.sv
    |-- file.f
    `-- 01_run
```

## VCS Run

Run the complete compile and simulation flow from `01_RTL`:

```sh
sh 01_run
```

Compile once and rerun with a chosen seed:

```sh
make -f ../00_TESTBED/makefile compile
make -f ../00_TESTBED/makefile run SEED=1
```

Generated logs and the simulator executable are written under `00_TESTBED/build/`. The FSDB waveform is written to `00_TESTBED/TESTBED.fsdb`.

## Verification Scope

- I-Cache cold miss, line hit, back-to-back hit throughput, LRU replacement and invalidation.
- D-Cache load hit/miss, write hit, write miss, write-through and no-write-allocate behavior.
- Byte write strobes, CPU response backpressure and AXI channel backpressure.
- AXI read/write error propagation to the CPU response.
- Posted stores are not covered here. `RISC-V-Processor/Testbench/D_Cache_Test.py` tests them in the Vivado simulator.
- SVA payload-stability, AXI attribute and reset checks.
