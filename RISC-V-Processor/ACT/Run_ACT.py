#!/usr/bin/env python3
"""
Run the RISC-V Architectural Certification Tests (ACT 4.0) on Vivado xsim.

Every ELF already contains the results expected by the Sail reference model
and checks itself, then writes 1 (pass) or 3 (fail) to tohost.

Usage:
    python ACT/Run_ACT.py                    run every ELF in build/act_elfs
    python ACT/Run_ACT.py --filter M/        run ELFs whose path contains "M/"
    python ACT/Run_ACT.py --gate             run on the post-implementation netlist
"""

import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import sim_flow  # noqa: E402


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--elfs', type=Path, default=sim_flow.BUILD / 'act_elfs')
    parser.add_argument('--filter', default='', help='only run ELFs whose relative path contains this text')
    parser.add_argument('--gate', action='store_true', help='use the netlist from build/impl')
    parser.add_argument('--jobs', type=int, default=8)
    parser.add_argument('--max-cycles', type=int, default=5000000)
    options = parser.parse_args()

    elfs = {path.relative_to(options.elfs).as_posix(): path for path in sorted(options.elfs.rglob('*.elf'))}
    elfs = {name: path for name, path in elfs.items() if options.filter in name}
    if not elfs:
        raise SystemExit(f'No ELF found in {options.elfs}; build them with ACT/build_elfs.sh first')

    if options.gate:
        folder = sim_flow.build_gate('act_gate')
    else:
        folder = sim_flow.build_rtl('act_rtl_' + options.elfs.name)

    # Largest programs first, so that no long test is left running alone at the end.
    tests = []
    for name, path in sorted(elfs.items(), key=lambda item: -item[1].stat().st_size):
        segments, symbols = sim_flow.read_elf(path)
        test = name[:-len('.elf')].replace('/', '-')
        image = folder / f'{test}.hex'
        sim_flow.write_image(image, segments)
        tests.append((test, [f'IMAGE={image.as_posix()}', f'TOHOST={symbols["tohost"]:x}',
                             f'CONSOLE={symbols["console"]:x}', f'MAX_CYCLES={options.max_cycles}']))
    results = sim_flow.run_tests(folder, tests, options.jobs)

    failed = 0
    for name, (status, log) in sorted(results.items()):
        failed += status != 'PASS'
        print(f'{status:<12} {name}')
        if status != 'PASS':
            for line in [line for line in log.splitlines() if line.startswith(('[CONSOLE]', '[RESULT]', 'Fatal', 'ERROR'))][:12]:
                print(f'    {line}')
    print(f'\n{len(results) - failed}/{len(results)} ACT tests passed')
    sys.exit(1 if failed else 0)


if __name__ == '__main__':
    main()
