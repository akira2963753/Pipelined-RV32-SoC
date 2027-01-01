#!/usr/bin/env python3
"""Stress the D-Cache and its store buffer with a memory of random delay.

  python Testbench/D_Cache_Test.py
  python Testbench/D_Cache_Test.py --seeds 16 --requests 500000
"""

import argparse
import re
import shutil
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import sim_flow

parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
parser.add_argument('--seeds', type=int, default=4)
parser.add_argument('--requests', type=int, default=200000)
parser.add_argument('--jobs', type=int, default=4)
options = parser.parse_args()

CACHE = sim_flow.REPO / 'ip/CACHE/01_RTL'
folder = sim_flow.BUILD / 'd_cache'
shutil.rmtree(folder, ignore_errors=True)
folder.mkdir(parents=True)
sim_flow.tool('xvlog', ['-sv', sim_flow.REPO / 'ip/AXI4/01_RTL/AXI4_PKG.sv', CACHE / 'Store_Buffer.sv',
                        CACHE / 'D_Cache.sv', sim_flow.ROOT / 'Testbench/D_Cache_tb.sv'], folder)
sim_flow.tool('xelab', ['D_Cache_tb', '-s', 'snap', '--debug', 'typical', '-timescale', '1ns/1ps'], folder)

tests = [(f'seed{seed}', [f'SEED={seed}', f'REQUESTS={options.requests}']) for seed in range(1, options.seeds + 1)]
results = sim_flow.run_tests(folder, tests, options.jobs)
failed = 0
for name, _ in tests:
    status, log = results[name]
    failed += status != 'PASS'
    detail = re.search(r'^\[INFO\] (.*)$|^(Fatal: .*)$', log, re.M)
    print(status, name + ':', (detail.group(1) or detail.group(2)) if detail else log[-500:])
sys.exit(1 if failed else 0)
