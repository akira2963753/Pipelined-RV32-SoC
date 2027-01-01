#!/usr/bin/env python3
"""
Timing simulation: run a few programs on the complete post-route netlist with
its SDF delays at the implemented clock period.

Static timing analysis is the timing sign-off. This run confirms that reset,
constraints and the netlist agree with it on real programs. The final memory
must also equal the memory left by the RTL.

The netlist is flattened and elaborated once for all programs. The whole run
takes about an hour. It uses maximum delays, so it does not check hold times.

Usage (after Script.tcl and ACT/Random_Test.py):
    python ACT/Timing_Test.py [--jobs N]
"""

import argparse
import re
import shutil
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import sim_flow  # noqa: E402
from flatten_netlist import flat, flatten  # noqa: E402

PROGRAMS = {
    'random': sim_flow.BUILD / 'random_rtl/seed1.elf',
    'mulh': sim_flow.BUILD / 'act_elfs/rv32i/M/M-mulh-00.elf',
    'fence_i': sim_flow.BUILD / 'act_elfs/rv32i/Zifencei/Zifencei-fence.i-00.elf',
    'exceptions': sim_flow.BUILD / 'act_elfs/priv/Exceptions/Exceptions_Sm-00.elf',
}


def write_memory_access(path, netlist, sdf, design):
    """Generate the testbench code that loads, dumps and observes the memory."""
    cells = re.findall(r'\(\* ram_addr_begin = "(\d+)" \*\)\s*\(\* ram_addr_end = "(\d+)" \*\)\s*\(\* ram_offset = "0" \*\)\s*'
                       r'\(\* ram_slice_begin = "(\d+)" \*\)\s*\(\* ram_slice_end = "(\d+)" \*\)\s*'
                       r'RAMB36E2 #\([^;]*?\.READ_WIDTH_B\((\d+)\)[^;]*?\\(BANK\[(\d+)\]\.\S+) ', netlist)
    covered = {(int(bank), int(begin), int(low)) for begin, _, low, _, _, _, bank in cells}
    regular = all(int(end) == int(begin) + 4095 and int(high) == int(low) + 7 and width == '9'
                  for begin, end, low, high, width, _, _ in cells)
    expected = {(bank, begin, low) for bank in range(3) for begin in range(0, 16384, 4096) for low in range(0, 32, 8)}
    if not regular or len(cells) != len(expected) or covered != expected:
        raise SystemExit('unexpected block RAM mapping in the netlist')
    delays = re.findall(r'\(INTERCONNECT ACLK_IBUF_BUFG_inst/O \S+ \([\d.]+:[\d.]+:([\d.]+)\)', sdf)
    if len(delays) < len(cells):
        raise SystemExit('no clock tree delays in the SDF file')
    with open(path, 'w', encoding='ascii') as code:
        code.write(f'localparam real MEMORY_CLK_DELAY = {min(map(float, delays)) / 1000};\n')
        # The cell model keeps its contents in an array of single bits.
        for event, copy in (('load_memory', '{cell}[i*8+j] = {word}[{low}+j];'), ('save_memory', '{word}[{low}+j] = {cell}[i*8+j];')):
            code.write(f'always @({event}) begin\n    for(int i = 0; i < 4096; i++) begin\n        for(int j = 0; j < 8; j++) begin\n')
            for begin, _, low, _, _, name, bank in cells:
                cell = f'u_dut.\\{flat("u_memory/" + name)} .mem'
                word = f'memory_image[{bank}*BANK_DEPTH+{begin}+i]'
                code.write('            ' + copy.format(cell=cell, word=word, low=low) + '\n')
            code.write('        end\n    end\nend\n')
        port = {name: design.bus('u_memory/', name) for name in ('clk', 'port_b_en', 'port_b_we', 'port_b_addr', 'port_b_wdata')}
        code.write(f'assign memory_clk = {port["clk"]};\n'
                   f'assign memory_write = {port["port_b_en"]} && ({port["port_b_we"]} != 0);\n'
                   f"assign store_addr = {{{port['port_b_addr']}, 2'b00}};\n"
                   f'assign store_data = {port["port_b_wdata"]};\n')


def build(folder, implementation, period):
    """Compile the annotated netlist and testbench into a snapshot folder."""
    netlist = implementation / 'RISCV_PROCESSOR_timesim.v'
    sdf = implementation / 'RISCV_PROCESSOR_timesim.sdf'
    design = flatten(netlist, sdf, folder, 'RISCV_PROCESSOR')
    write_memory_access(folder / 'timing_memory.svh', netlist.read_text(encoding='utf-8'), sdf.read_text(encoding='utf-8'), design)
    sim_flow.tool('xvlog', ['-sv', '-i', '.', '-d', 'GATE', '-d', 'TIMING_SIM', 'netlist.v', sim_flow.TESTBENCH], folder)
    # The error limits default to 100%: with only the reject limits at zero, a
    # short glitch leaves a LUT output at X for good.
    sim_flow.tool('xelab', ['RISCV_PROCESSOR_tb', 'glbl', '-s', 'snap', '--debug', 'typical', '-L', 'simprims_ver',
                            '-L', 'secureip', '-timescale', '1ns/1ps', '-maxdelay', '-transport_int_delays',
                            '-pulse_r', '0', '-pulse_int_r', '0', '-pulse_e', '0', '-pulse_int_e', '0',
                            '-generic_top', f'CLK_PERIOD={period}'], folder, timeout=7200)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--jobs', type=int, default=4)
    options = parser.parse_args()

    timing = (sim_flow.BUILD / 'impl/timing_route.rpt').read_text()
    period = float(re.search(r'^\S+\s+\{[^}]*\}\s+([\d.]+)', timing, re.M).group(1))
    rtl = sim_flow.build_rtl('timing_rtl')
    folder = sim_flow.BUILD / 'timing_gate'
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    build(folder, sim_flow.BUILD / 'impl', period)

    def tests(output, max_cycles):
        for name, elf in PROGRAMS.items():
            segments, symbols = sim_flow.read_elf(elf)
            sim_flow.write_image(output / f'{name}.hex', segments)
            yield name, [f'IMAGE={(output / name).as_posix()}.hex', f'DUMP={(output / name).as_posix()}.dump',
                         f'TOHOST={symbols["tohost"]:x}', f'MAX_CYCLES={max_cycles[name]}']

    expected = sim_flow.run_tests(rtl, list(tests(rtl, dict.fromkeys(PROGRAMS, 300000))), options.jobs)
    # The netlist takes the same number of cycles, so a hang ends soon after that.
    cycles = {name: int(re.search(r'cycles=(\d+)', log).group(1)) for name, (_, log) in expected.items()}
    actual = sim_flow.run_tests(folder, list(tests(folder, {name: count + 200 for name, count in cycles.items()})),
                                options.jobs, timeout=14400)
    failed = 0
    for name in PROGRAMS:
        status, log = actual[name]
        # Match the full message: a crash of xsim on exit prints ACCESS_VIOLATION.
        violations = len(re.findall(r'timing violation in scope', log, re.I))
        same = expected[name][0] == status == 'PASS' and \
            (rtl / f'{name}.dump').read_bytes() == (folder / f'{name}.dump').read_bytes()
        passed = same and not violations
        failed += not passed
        print(f'{"PASS" if passed else "FAIL"} {name}: {status}, memory {"matches" if same else "differs from"} RTL, '
              f'{violations} timing violations at {period} ns')
    sys.exit(1 if failed else 0)


if __name__ == '__main__':
    main()
