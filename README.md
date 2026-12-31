# Pipelined RV32 SoC

A synthesizable 32-bit RISC-V processor with a five-stage pipeline, dynamic
branch prediction, private L1 instruction/data caches, and independent AXI4
memory buses.

This repository contains the CPU core, standalone cache and AXI4 verification
environments, the integrated processor, architecture documents, and an
automated Vivado regression flow.

## Current status

- ISA: `RV32IM_Zicsr_Zicntr_Zifencei`, M-mode only, no interrupts
- Pipeline: IF, ID, EX, MEM, WB with precise exceptions taken in MEM
- Hazard handling: forwarding, load-use stall, pipeline flush
- Branch prediction: BHT with 2-bit counters and a BTB
- Multiply/divide: DSP multiplier and a 32-cycle iterative divider
- L1 caches: two-way set associative, 64 sets, eight 32-bit words per line
- D-Cache policy: write-through, no-write-allocate
- Memory interface: full AXI4 with 4-bit transaction IDs, eight-beat refills
- Memory: 192 KiB unified dual-port block RAM
- Target: ZCU104 (`xczu7ev-ffvc1156-2-e`) at 250 MHz
- Verification: ACT 4.0 and random programs against Sail, on the RTL and on the
  post-route netlist

## Architecture

![System architecture](SPEC/Report/System%20Architecture.svg)

![Processor pipeline](SPEC/Report/RISC-V%20Processor.svg)

The editable sources are the `.drawio` files in [`SPEC/Report/`](SPEC/Report/).

Instructions commit in MEM. Exceptions travel down the pipeline with their
instruction, so stores, CSR writes and traps always take effect in program
order. `FENCE.I` waits for older stores, invalidates the I-Cache and restarts
fetching at the next instruction.

The instruction and data buses each use one port of the same memory. A read on
port A in the same cycle as a write to the same word on port B returns
undefined data, so software must execute `FENCE.I` before running code that it
has modified.

## Repository layout

```text
.
|-- five-stage-example/          # Frozen educational five-stage CPU reference
|-- ip/
|   |-- AXI4/                    # AXI4-to-BRAM bridge RTL and standalone tests
|   `-- CACHE/
|       |-- 00_TESTBED/          # Combined cache VCS verification
|       `-- 01_RTL/              # I-Cache and D-Cache RTL
|-- RISC-V-Processor/            # Integrated processor and Vivado flow
|   |-- RTL/
|   |-- Testbench/               # Testbench with AXI4 assertions
|   |-- ACT/                     # ACT 4.0 configuration and test runners
|   |-- sim_flow.py              # Shared xsim helpers
|   |-- Script.tcl               # Synthesis and implementation
|   `-- Constrant.xdc
|-- SPEC/                        # Architecture documents and diagrams
|-- LICENSE
`-- README.md
```

## Supported instructions

| Group | Instructions |
|---|---|
| Integer register | `ADD SUB SLL SLT SLTU XOR SRL SRA OR AND` |
| Integer immediate | `ADDI SLTI SLTIU XORI ORI ANDI SLLI SRLI SRAI` |
| Multiply/divide | `MUL MULH MULHSU MULHU DIV DIVU REM REMU` |
| Load | `LB LH LW LBU LHU` |
| Store | `SB SH SW` |
| Branch | `BEQ BNE BLT BGE BLTU BGEU` |
| Jump | `JAL JALR` |
| Upper immediate | `LUI AUIPC` |
| CSR | `CSRRW CSRRS CSRRC CSRRWI CSRRSI CSRRCI` |
| System | `FENCE FENCE.I ECALL EBREAK MRET WFI` (`WFI` is a no-op) |

Misaligned loads, stores and jump targets, illegal instructions and bus errors
raise exceptions.

## Verification

### Requirements

- Python 3
- Vivado 2025.1 with Zynq UltraScale+ devices, on `PATH`, under `C:\Xilinx`, or named by `VIVADO_BIN`
- WSL or Linux with the ACT 4.0 tools in `~/act4`, only to build test programs:
  - `riscv-arch-test/`: [riscv/riscv-arch-test](https://github.com/riscv/riscv-arch-test), branch `act4`
  - `tools/bin/`: `uv` and `sail_riscv_sim` 0.17.1
  - `gcc/bin/`: `riscv32-unknown-elf-gcc` 15 or later

### Architectural tests

[ACT 4.0](https://github.com/riscv/riscv-arch-test) programs contain the
results expected by the Sail reference model and check themselves.

```powershell
cd RISC-V-Processor
wsl bash ACT/build_elfs.sh      # once, or after a configuration change
python ACT/Run_ACT.py
```

### Random programs

ACT tests one instruction at a time. `Random_Test.py` generates programs that
mix dependent instructions, cache conflicts, traps and self-modifying code, and
compares every committed instruction with Sail.

```powershell
python ACT/Random_Test.py
```

### Synthesis and gate-level simulation

```powershell
vivado -mode batch -source Script.tcl   # writes build/impl
python ACT/Run_ACT.py --gate            # all ACT programs on the netlist
python ACT/Random_Test.py --gate        # random programs on the netlist
python ACT/Timing_Test.py               # post-route netlist with SDF delays
```

`--gate` uses the post-route netlist for everything except the memory module,
which stays RTL. `Timing_Test.py` uses the complete netlist, including the
block RAMs, and takes about an hour. It flattens the netlist first, because xsim
2025.1 applies wrong interconnect delays below the top level. The delays are the
maximum values, so hold times are covered by static timing analysis only.

### Results

| Check | Result |
|---|---|
| ACT 4.0 on RTL (I, M, Zicsr, Zicntr, Zifencei, Sm, exceptions) | 89/89 pass |
| Random programs on RTL against Sail | 32/32 match, 66,826 instructions |
| Implementation on xczu7ev-ffvc1156-2-e | 250 MHz, WNS +0.448 ns, WHS +0.013 ns |
| Resources | 6,383 LUTs, 3,717 registers, 48 block RAMs, 4 DSPs |
| ACT 4.0 on the post-route netlist | 89/89 pass |
| Random programs on the post-route netlist against RTL | 32/32 leave the same memory |
| Timing simulation with SDF delays, 4 programs at 250 MHz | 4/4 leave the same memory as the RTL, no timing violations |

`ACLK` is the 250 MHz core clock. The top level has no clock generator and no
pin assignment for the ZCU104 yet, so `Script.tcl` does not write a bitstream.

The standalone AXI4 and cache environments under [`ip/`](ip/) target VCS.

## License

This project is released under the [MIT License](LICENSE).
