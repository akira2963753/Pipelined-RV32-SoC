# Pipelined RV32 SoC

A synthesizable 32-bit RISC-V processor with a five-stage pipeline, dynamic
branch prediction, separate L1 instruction and data caches, AXI4 memory buses and
a UART. It runs at 250 MHz on the AMD ZCU104 board and is verified against the
Sail reference model, both as RTL and as a post-route netlist.

- [Features](#features)
- [Quick start](#quick-start)
- [Architecture](#architecture)
- [Programming model](#programming-model)
- [Repository layout](#repository-layout)
- [Verification](#verification)
- [Results](#results)
- [Running on the ZCU104](#running-on-the-zcu104)
- [Troubleshooting](#troubleshooting)
- [Limitations](#limitations)

## Features

| Item | Implementation |
|---|---|
| ISA | `RV32IM_Zicsr_Zicntr_Zifencei`, M-mode only |
| Pipeline | IF, ID, EX, MEM, WB, in order, one instruction per cycle at most |
| Hazards | Forwarding from MEM and WB, load-use stall, pipeline flush |
| Branch prediction | 64-entry BHT with 2-bit counters, 64-entry tagged BTB |
| Multiply/divide | Pipelined DSP multiplier, iterative divider with one quotient bit per cycle |
| L1 caches | 4 KiB each, two ways, 64 sets, 32-byte lines, LRU |
| D-Cache policy | Write-through, no write allocate |
| Store buffer | Eight stores, written to memory in program order |
| Buses | Separate 32-bit AXI4 instruction and data buses, eight-beat refills |
| Memory | 192 KiB unified dual-port block RAM |
| Console | Transmit-only UART, 115200 baud |
| Target | ZCU104, `xczu7ev-ffvc1156-2-e`, 250 MHz |

## Quick start

To try the processor in simulation, only Python 3 and Vivado 2025.1 are needed.
The demo program is already built.

```powershell
git clone https://github.com/akira2963753/Pipelined-RV32-SoC.git
cd Pipelined-RV32-SoC/RISC-V-Processor
python Board/Board_Test.py
```

The program prints this text on the simulated UART:

```text
Hello from RV32IM on ZCU104
Primes below 1000: 168
Cycles: 13947, instructions: 10322
PASS
```

From here, [run it on the board](#running-on-the-zcu104) or
[run the architectural tests](#architectural-tests).

## Architecture

![System architecture](SPEC/Report/System%20Architecture.svg)

![Processor pipeline](SPEC/Report/RISC-V%20Processor.svg)

This figure shows the main datapath only. The
[detailed pipeline diagram](SPEC/Report/RISC-V%20Processor%20Detail.svg) adds the
control signals, hazard handling and traps. It uses the signal names of the RTL,
with fields of the pipeline registers shortened: `ex_pc` is `ex_packet.pc`.

The `.drawio` files with the same names in [`SPEC/Report/`](SPEC/Report/) are the
editable sources. The other files in that folder describe earlier versions.

### Pipeline

| Stage | Work |
|---|---|
| IF | Predict the next PC, request the instruction from the I-Cache |
| ID | Decode, read registers, select forwarding, detect load-use hazards |
| EX | ALU, multiply/divide, resolve branches, check alignment |
| MEM | D-Cache access, CSR access, commit and traps |
| WB | Write the register file |

- **Fetch** runs ahead of the other stages. A queue holds up to four requests, so
  an I-Cache miss inserts bubbles and does not stop older instructions.
- **Branches** resolve in EX. The predicted next PC is compared with the real one,
  which also catches a stale BTB target.
- **Instructions commit in MEM.** Exceptions travel down the pipeline with their
  instruction, so stores, CSR writes and traps take effect in program order.
- **`FENCE.I`** waits until older stores are in memory, invalidates the I-Cache and restarts
  fetching at the next instruction.

### Instruction cost

Cycles measured in RTL simulation, with the code already in the I-Cache:

| Case | Cycles |
|---|---:|
| ALU instruction, CSR access, correctly predicted branch | 1 |
| Load, D-Cache hit | 2 |
| Load, D-Cache miss | 13 |
| Store to memory | 1 |
| Store to memory, store buffer full | 3 |
| Multiply | 4 |
| Divide or remainder | 35 |
| Mispredicted branch or jump | 5 |
| Extra stall when the next instruction uses a load or CSR result | 1 |

The demo program averages 1.35 cycles per instruction.

### Store buffer

A store to the block RAM is finished when the D-Cache accepts it. The cache is
updated in the next cycle, and the store waits in the buffer for the data bus.

- **Loads that hit** do not wait for the buffer, because the cache already has the
  new data.
- **Loads that miss** read the line from memory. They wait only while the buffer
  holds a store to the same cache set, and pass all other stores.
- **Stores outside the block RAM**, such as the UART, first wait for the buffer to
  empty and then for the bus response. Access faults therefore stay precise.

### Memory and buses

Each AXI4 bus has its own port of the same block RAM, so instruction refills and
data accesses do not compete. A read on the instruction port in the same cycle as
a write to the same word returns undefined data. Software must therefore execute
`FENCE.I` before running code that it has modified.

Writes to the UART address leave the data path before the data bus. All other
accesses go to the memory bus, which answers an address outside the memory with a
decode error.

### Configuration

Parameters of `RISCV_PROCESSOR`:

| Parameter | Default | Meaning |
|---|---|---|
| `MEM_DEPTH` | `49152` | Memory size in 32-bit words |
| `MEM_INIT_FILE` | `""` | Prefix of the memory images, `<prefix>_<bank>.hex`, one per 64 KiB |
| `RESET_VECTOR` | `32'h0000_0000` | First instruction address |
| `UART_CLKS_PER_BIT` | `2170` | Core clock frequency divided by the baud rate |

Predictor, cache and store buffer sizes are defined in
[`RTL/SYSTEM_DEF.vh`](RISC-V-Processor/RTL/SYSTEM_DEF.vh).

## Programming model

### Memory map

| Address | Size | Content |
|---|---|---|
| `0x0000_0000` to `0x0002_FFFF` | 192 KiB | Program and data. Execution starts at address 0 after reset |
| `0x1000_0000` | 1 byte | UART transmit register, write only |

Any other address raises an access fault. So does a load from the UART address.
A store to the UART waits until the previous byte has been sent, so software does
not poll a status register:

```c
*(volatile uint8_t *)0x10000000 = 'A';
```

### Instructions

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

### CSRs

| CSR | Behavior |
|---|---|
| `mstatus` | `MIE` and `MPIE` are writable, `MPP` is always M-mode |
| `misa` | Reads as RV32IM |
| `mtvec` | Direct mode only |
| `mepc`, `mcause`, `mtval`, `mscratch` | Read and write |
| `mcycle(h)`, `minstret(h)` | 64-bit counters, writable |
| `mcountinhibit` | Stops `mcycle` or `minstret` |
| `cycle(h)`, `time(h)`, `instret(h)` | Read-only copies. `time` counts core clock cycles |
| `mie`, `mip`, `mstatush`, machine ID and `mhpm` CSRs | Read as zero |

An access to any other CSR, or a write to a read-only one, is an illegal
instruction.

### Exceptions

| `mcause` | Exception | `mtval` |
|---:|---|---|
| 0 | Instruction address misaligned | Jump or branch target |
| 1 | Instruction access fault | PC |
| 2 | Illegal instruction | Instruction |
| 3 | Breakpoint (`EBREAK`) | PC |
| 4, 6 | Load or store address misaligned | Data address |
| 5, 7 | Load or store access fault | Data address |
| 11 | `ECALL` | 0 |

Exceptions are precise: `mepc` holds the PC of the instruction that caused it, and
no younger instruction takes effect.

## Repository layout

```text
.
|-- RISC-V-Processor/            # Integrated processor and Vivado flow
|   |-- RTL/                     # CPU, UART, memory and top level
|   |-- Testbench/               # Processor testbench with AXI4 assertions, D-Cache stress test
|   |-- ACT/                     # ACT 4.0 configuration and test runners
|   |-- Board/                   # ZCU104 top level, pins, demo program and bitstream flow
|   |-- sim_flow.py              # Shared xsim helpers
|   |-- Script.tcl               # Synthesis and implementation of the processor alone
|   `-- Constrant.xdc            # 250 MHz clock constraint
|-- ip/
|   |-- AXI4/                    # AXI4-to-BRAM bridge and its VCS testbench
|   `-- CACHE/                   # I-Cache, D-Cache and their VCS testbench
|-- five-stage-example/          # Earlier teaching version of the CPU, kept for reference
|-- SPEC/                        # AXI4 specification and diagrams
|-- LICENSE
`-- README.md
```

All generated files go to `RISC-V-Processor/build/`, which Git ignores.

## Verification

Each step checks something that the previous one cannot:

| Step | What it checks |
|---|---|
| Architectural tests (ACT 4.0) | Every instruction, CSR and exception against Sail results |
| Random programs | Hazards, cache conflicts, traps and self-modifying code, instruction by instruction against Sail |
| D-Cache stress test | Loads, stores and invalidations against a memory with random delays |
| Gate-level simulation | That synthesis and implementation kept the behavior |
| Timing simulation | Reset, constraints and netlist with real delays at 250 MHz |
| Board simulation | Clock, reset, UART and the program inside the memory |

The testbench also checks the AXI4 handshakes with assertions in every RTL run.

### Requirements

- Python 3
- Vivado 2025.1 with Zynq UltraScale+ devices, on `PATH`, under `C:\Xilinx`, or named by `VIVADO_BIN`
- WSL or Linux with the ACT 4.0 tools in `~/act4`, only to build test programs:
  - `riscv-arch-test/`: [riscv/riscv-arch-test](https://github.com/riscv/riscv-arch-test), branch `act4`
  - `tools/bin/`: `uv` and `sail_riscv_sim` 0.17.1
  - `gcc/bin/`: `riscv32-unknown-elf-gcc` 15 or later

On Windows, the random tests call a WSL distribution named `Ubuntu`. Set
`ACT_HOME` inside WSL if the tools are in another folder.

Run all commands below in `RISC-V-Processor/`.

### Architectural tests

[ACT 4.0](https://github.com/riscv/riscv-arch-test) programs contain the
results expected by the Sail reference model and check themselves.

```powershell
wsl bash ACT/build_elfs.sh              # once, or after a configuration change
python ACT/Run_ACT.py                   # all programs
python ACT/Run_ACT.py --filter M/       # only the M extension
```

### Random programs

`Random_Test.py` generates programs, runs them on the RTL and on Sail, and
compares every committed instruction and register write.

```powershell
python ACT/Random_Test.py                       # seeds 1 to 32
python ACT/Random_Test.py --count 8 --seed 100  # other seeds
```

### D-Cache stress test

The block RAM always answers after the same delay. This test drives the D-Cache
alone with a memory that changes its speed, and checks every load, the order of
the stores and the final memory contents. It needs only Python and Vivado.

```powershell
python Testbench/D_Cache_Test.py
```

### Synthesis and gate-level simulation

```powershell
vivado -mode batch -source Script.tcl   # writes build/impl
python ACT/Run_ACT.py --gate            # all ACT programs on the netlist
python ACT/Random_Test.py --gate        # random programs on the netlist
python ACT/Timing_Test.py               # post-route netlist with SDF delays
```

`Script.tcl` implements the processor alone and does not write a bitstream. It
also accepts an output folder and a clock period in ns:

```powershell
vivado -mode batch -source Script.tcl -tclargs build/fast 3.5
```

`--gate` uses the post-route netlist for everything except the memory module,
which stays RTL so that each test can load its own program. `Timing_Test.py` uses
the complete netlist, including the block RAMs, and takes over an hour. Run
`Random_Test.py` first, because it uses one of those programs. The delays are the
maximum values, so hold times are covered by static timing analysis only.

### Standalone IP tests

The environments in [`ip/`](ip/) test the AXI4 bridge and the caches alone. They
need Synopsys VCS, and Verdi for the FSDB waveforms:

```sh
cd ip/AXI4/01_RTL && sh 01_run      # from the repository root
cd ip/CACHE/01_RTL && sh 01_run     # from the repository root
```

See [`ip/CACHE/README.md`](ip/CACHE/README.md) for the cache test scope.

## Results

### Tests

| Check | Result |
|---|---|
| ACT 4.0 on RTL | 89/89 pass |
| Random programs on RTL against Sail | 96/96 match, 200,451 instructions |
| D-Cache stress test | 4/4 seeds pass, 800,000 requests |
| ACT 4.0 on the post-route netlist | 89/89 pass |
| Random programs on the post-route netlist | 96/96 leave the same memory as the RTL |
| Timing simulation with SDF delays at 250 MHz | 4/4 leave the same memory as the RTL, no timing violations |
| Demo program in RTL simulation of the board top | Complete UART output |
| Demo program on the routed board netlist | First word received at 115200 baud |

The 89 ACT programs are 39 for I, 8 for M, 6 for Zicsr, 2 for Zicntr, 1 for
Zifencei, 29 for M-mode and 4 for exceptions.

### Implementation

Post-route results for `xczu7ev-ffvc1156-2-e` at 250 MHz:

| | Processor alone | ZCU104 board top |
|---|---:|---:|
| Setup slack (WNS) | +0.368 ns | +0.202 ns |
| Hold slack (WHS) | +0.012 ns | +0.004 ns |
| LUTs | 6,717 (2.9%) | 6,775 (2.9%) |
| Registers | 3,772 (0.8%) | 3,820 (0.8%) |
| Block RAMs (36 Kb) | 48 (15.4%) | 48 (15.4%) |
| DSPs | 4 (0.2%) | 4 (0.2%) |

Each cache uses about a quarter of the LUTs of the processor, because its tags and
data are in distributed RAM.

## Running on the ZCU104

`Board/ZCU104_TOP.sv` makes the 250 MHz core clock from the 125 MHz board clock
and connects the reset button, the UART and two LEDs.

| Signal | Pin | Use |
|---|---|---|
| `CLK_125_P`, `CLK_125_N` | F23, E23 | 125 MHz differential clock |
| `CPU_RESET` | M11 | Push button, restarts the program |
| `UART_TXD` | C19 | Serial output to the USB JTAG/UART port |
| `LED[0]` | D5 | On when the core clock is stable |
| `LED[1]` | D6 | Blinks while the core clock runs |

### Build and program

```powershell
vivado -mode batch -source Board/Board.tcl      # writes build/board/ZCU104_TOP.bit
python Board/Board_Test.py --gate               # optional: simulate the routed netlist
```

1. Connect the USB JTAG/UART port of the board to the computer and power it on.
2. Open the serial port of the PL UART at 115200 baud, 8 data bits, no parity,
   1 stop bit. The board adds several serial ports, so try each one.
3. Program `build/board/ZCU104_TOP.bit` with the Vivado Hardware Manager.
4. Press `CPU_RESET` to run the program again. The output is the text shown in
   [Quick start](#quick-start).

### Use your own program

The demo is in [`Board/program/`](RISC-V-Processor/Board/program/). `start.S` sets
up the stack and the trap handler, and `link.ld` places the program at address 0.

1. Edit `main.c`. There is no C library, so only the compiler support functions
   are available.
2. Build the memory images in WSL or Linux:

   ```powershell
   wsl bash Board/program/build.sh
   ```

3. Simulate the program. The test waits for a line with `PASS`:

   ```powershell
   python Board/Board_Test.py
   ```

4. Run `Board.tcl` again. The program is part of the bitstream, so every new
   program needs a new bitstream.

## Troubleshooting

| Problem | Cause and solution |
|---|---|
| `Vivado not found` | Add Vivado to `PATH`, or set `VIVADO_BIN` to its `bin` folder |
| `No ELF found` | Run `ACT/build_elfs.sh` in WSL first |
| Synthesis stops with `Synth 8-311` | Vivado would drop the memory contents. `Board.tcl` turns this warning into an error, because the board would start without a program |
| No text on the serial port | Try the other serial ports of the board, then check that LED 0 is on and press `CPU_RESET` |

The simulation scripts also work around three problems of xsim 2025.1:

- Without `--debug typical`, one AXI4 signal stays unknown and the core hangs.
- Interconnect delays are wrong for cells below the top level, so
  `ACT/flatten_netlist.py` makes the timing netlist flat.
- Pins of a bus get no interconnect delay at all, although xsim reports a
  successful annotation. The flat netlist drives them through explicit delay cells.

## Limitations

- The bitstream is checked in simulation only. It has not run on a real board yet.
- No interrupts and no timer. `WFI` is a no-op.
- No U-mode or S-mode, no virtual memory, no atomic, compressed or floating-point
  instructions.
- The UART only transmits, and a program can only be loaded with the bitstream.
- The caches are not coherent with each other. Use `FENCE.I` after modifying code.
- The AXI4 bridge accepts aligned, full-width `INCR` bursts only, with one read and
  one write in flight.

## License

This project is released under the [MIT License](LICENSE).
