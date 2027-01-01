#!/usr/bin/env python3
"""
Simulate the ZCU104 board top and read the text that it sends on the UART pin.

    python Board/Board_Test.py          # RTL, whole program at 5 Mbaud
    python Board/Board_Test.py --gate   # routed netlist, first word at 115200 baud
"""

import argparse
import shutil
import sys
from pathlib import Path

BOARD = Path(__file__).resolve().parent
sys.path.insert(0, str(BOARD.parent))
import sim_flow  # noqa: E402


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--gate', action='store_true')
    options = parser.parse_args()

    folder = sim_flow.BUILD / ('board_gate' if options.gate else 'board_rtl')
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    glbl = sim_flow.vivado_bin().parent / 'data/verilog/src/glbl.v'
    if options.gate:
        sources = ['-d', 'GATE', sim_flow.BUILD / 'board/ZCU104_TOP_funcsim.v']
        generics, plusargs = [], ['STOP=Hello', 'MAX_US=800']
    else:
        # The memory reads its image from the folder where the simulation runs.
        for image in (BOARD / 'program').glob('program_*.hex'):
            shutil.copy(image, folder)
        sources = ['-i', sim_flow.RTL, *sim_flow.RTL_SOURCES, BOARD / 'ZCU104_TOP.sv', glbl]
        generics, plusargs = ['-generic_top', 'BAUD_RATE=5000000'], ['STOP=PASS']
    sim_flow.tool('xvlog', ['-sv', *sources, BOARD / 'ZCU104_TOP_tb.sv'], folder)
    sim_flow.tool('xelab', ['ZCU104_TOP_tb', 'glbl', '-s', 'snap', '--debug', 'typical', '-timescale', '1ns/1ps',
                            '-L', 'unisims_ver', *generics], folder)
    arguments = ['snap', '-R']
    for plusarg in plusargs:
        arguments += ['-testplusarg', plusarg]
    log = sim_flow.tool('xsim', arguments, folder, timeout=3600)
    lines = [line for line in log.splitlines() if line.startswith(('[UART]', '[RESULT]', '[ERROR]', 'Fatal'))]
    print('\n'.join(lines))
    sys.exit(0 if any(line.startswith('[RESULT] PASS') for line in lines) else 1)


if __name__ == '__main__':
    main()
