#!/usr/bin/env python3
"""
Random program test: compare every committed instruction with the Sail model.

ACT checks one instruction at a time; these programs mix dependent
instructions, cache conflicts, traps and FENCE.I to stress the pipeline.

Usage:
    python ACT/Random_Test.py                    32 programs, seeds 1 to 32
    python ACT/Random_Test.py --count 8 --seed 100
    python ACT/Random_Test.py --gate             also run the netlist from build/impl
                                                 and compare the final memory with the RTL
"""

import argparse
import random
import re
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import sim_flow  # noqa: E402

BLOCKS = 260
REGS = [f'x{index}' for index in range(1, 14)]   # few registers create many hazards
BASES = ['x20', 'x21', 'x22', 'x23']             # 2 KiB apart: they share cache sets

HEADER = """
.section .text.init
.globl rvtest_entry_point
rvtest_entry_point:
    la x30, trap_handler
    csrw mtvec, x30
    la x20, data
    li x31, 2048
    add x21, x20, x31
    add x22, x21, x31
    add x23, x22, x31
    li x24, 0x40000000
"""

# x30 and x29 are reserved: x29 is where to resume after a failed fetch.
FOOTER = """
finish:
    li x1, 1
    la x2, tohost
    sw x1, 0(x2)
    sw x0, 4(x2)
halt:
    j halt
.balign 4
trap_handler:
    csrr x30, mtval
    csrr x30, mcause
    addi x30, x30, -1
    beqz x30, fetch_fault
    csrr x30, mepc
    addi x30, x30, 4
    csrw mepc, x30
    mret
fetch_fault:
    csrw mepc, x29
    mret
.section .tohost,"aw"
.balign 64
.globl tohost
tohost: .dword 0
.globl fromhost
fromhost: .dword 0
.section .data
.balign 4096
data:
"""

ALU_R = ['add', 'sub', 'sll', 'slt', 'sltu', 'xor', 'srl', 'sra', 'or', 'and']
MULDIV = ['mul', 'mulh', 'mulhsu', 'mulhu', 'div', 'divu', 'rem', 'remu']
ALU_I = ['addi', 'slti', 'sltiu', 'xori', 'ori', 'andi']
BRANCH = ['beq', 'bne', 'blt', 'bge', 'bltu', 'bgeu']
LOADS = {'lb': 1, 'lbu': 1, 'lh': 2, 'lhu': 2, 'lw': 4}
STORES = {'sb': 1, 'sh': 2, 'sw': 4}


def generate(seed):
    """Return the assembly text of one random program."""
    rng = random.Random(seed)
    reg = lambda: rng.choice(REGS)
    source = lambda: rng.choice(REGS + ['x0'])

    def simple():
        kind = rng.random()
        if kind < 0.35:
            return [f'{rng.choice(ALU_R)} {rng.choice(REGS + ["x0"])}, {source()}, {source()}']
        if kind < 0.55:
            return [f'{rng.choice(ALU_I)} {reg()}, {source()}, {rng.randint(-2048, 2047)}']
        if kind < 0.60:
            return [f'{rng.choice(["slli", "srli", "srai"])} {reg()}, {source()}, {rng.randint(0, 31)}']
        if kind < 0.66:
            return [f'{rng.choice(["lui", "auipc"])} {reg()}, {rng.choice([0, 1, 0x80000, 0xFFFFF, rng.getrandbits(20)])}']
        if kind < 0.74:
            return [f'{rng.choice(MULDIV)} {reg()}, {source()}, {source()}']
        table = LOADS if kind < 0.88 else STORES
        name = rng.choice(list(table))
        # A few sets only, so that lines are evicted and refilled often.
        offset = rng.choice([0, 32, 64]) + rng.randrange(0, 32, table[name])
        if rng.random() < 0.03:
            offset += 1
        return [f'{name} {reg()}, {offset}({rng.choice(BASES)})']

    lines = [f'    li {name}, {rng.choice([0, 1, -1, -2**31, rng.getrandbits(32)])}' for name in REGS]
    for block in range(BLOCKS):
        lines.append(f'block_{block}:')
        for _ in range(rng.randint(1, 6)):
            lines += simple()
        kind = rng.random()
        if kind < 0.35:
            target = rng.randint(block + 1, min(block + 3, BLOCKS))
            lines.append(f'{rng.choice(BRANCH)} {source()}, {source()}, block_{target}')
        elif kind < 0.50:
            lines += [f'li x25, {rng.randint(2, 12)}', f'loop_{block}:', *simple(), *simple(),
                      'addi x25, x25, -1', f'bnez x25, loop_{block}']
        elif kind < 0.58:
            target = rng.randint(block + 1, min(block + 3, BLOCKS))
            lines += [f'la x26, block_{target}', f'jalr {rng.choice(["x0", "x5", "x26"])}, {rng.choice([0, 1])}(x26)']
        elif kind < 0.62:
            lines.append(f'jal {reg()}, block_{rng.randint(block + 1, min(block + 3, BLOCKS))}')
        elif kind < 0.74:
            name = rng.choice(['csrrw', 'csrrs', 'csrrc'])
            if rng.random() < 0.5:
                lines.append(f'{name} {reg()}, mscratch, {source()}')
            else:
                lines.append(f'{name}i {reg()}, mscratch, {rng.randint(0, 31)}')
        elif kind < 0.77:
            lines.append(f'csrr {reg()}, {rng.choice(["minstret", "instret", "mstatus", "mepc", "mcause", "mtval", "misa"])}')
        elif kind < 0.79:
            lines.append(rng.choice(['ecall', 'ebreak', '.word 0', '.word 0xffffffff', 'csrw mhartid, x1', 'csrr x1, 0x7ff']))
        elif kind < 0.81:
            lines += [f'la x26, block_{block + 1}', 'addi x26, x26, 2', f'jalr {reg()}, 0(x26)']
        elif kind < 0.83:
            lines.append(rng.choice([f'lw {reg()}, 0(x24)', f'sw {reg()}, 4(x24)']))
        elif kind < 0.84:
            lines += [f'la x29, block_{block + 1}', 'jr x24']
        elif kind < 0.87:
            # Patch an instruction that is already in the I-Cache.
            word = (rng.getrandbits(11) << 20) | (rng.randint(1, 13) << 7) | 0x13
            lines += [f'la x26, patch_{block}', f'li x27, {word}', 'li x25, 2', f'patch_{block}: nop',
                      'sw x27, 0(x26)', 'fence.i', 'addi x25, x25, -1', f'bnez x25, patch_{block}']
        elif kind < 0.89:
            lines.append(rng.choice(['fence', 'wfi', 'nop']))
    lines.append(f'block_{BLOCKS}:')
    for index, name in enumerate(REGS):
        lines.append(f'    sw {name}, {4 * index}(x20)')
    data = [f'    .word {rng.getrandbits(32)}' for _ in range(2048 + 64)]
    return HEADER + '\n'.join(lines) + FOOTER + '\n'.join(data) + '\n'


BUILD_SCRIPT = r"""
set -euo pipefail
ACT_HOME="${ACT_HOME:-$HOME/act4}"
export PATH="$ACT_HOME/tools/bin:$ACT_HOME/gcc/bin:$PATH"
cd "$1"
export CORE_DIR=../../ACT/rv32im
one() {
    riscv32-unknown-elf-gcc -march=rv32im_zicsr_zifencei -mabi=ilp32 -nostdlib -nostartfiles \
        -Wl,--no-warn-rwx-segments -T "$CORE_DIR/link.ld" -o "$1.elf" "$1.S"
    sail_riscv_sim --config "$CORE_DIR/sail.json" --trace-instr --trace-gpr --trace-exception \
        --inst-limit 200000 --trace-output "$1.sail" "$1.elf" > "$1.sail.log" 2>&1
}
export -f one
ls *.S | sed 's/\.S$//' | xargs -P 8 -I{} bash -c 'one {}'
"""


def sail_trace(path):
    """Return [(pc, instr, register, value)] from a Sail trace."""
    records = []
    for line in path.read_text(errors='replace').splitlines():
        match = re.match(r'\[\d+\] \[M\]: 0x([0-9A-Fa-f]+) \(0x([0-9A-Fa-f]+)\)', line)
        if match:
            records.append([int(match[1], 16), int(match[2], 16), 0, 0])
            continue
        match = re.match(r'x(\d+) <- 0x([0-9A-Fa-f]+)', line)
        if match and records and int(match[1]):
            records[-1][2:] = [int(match[1]), int(match[2], 16)]
    return [tuple(record) for record in records]


def rtl_trace(path):
    """Return the same records from the testbench trace."""
    records = []
    for line in path.read_text().splitlines():
        fields = line.split()
        # A failed fetch has no instruction, so Sail prints nothing for it.
        if len(fields) > 3 and fields[2] == 'trap' and fields[3] == '1':
            continue
        written = len(fields) == 4 and fields[2].startswith('x')
        records.append((int(fields[0], 16), int(fields[1], 16),
                        int(fields[2][1:]) if written else 0, int(fields[3], 16) if written else 0))
    return records


def drop_final_loop(records):
    """Remove the jump to itself that ends every program.

    Sail stops at the store to tohost. The RTL repeats the jump until that store
    has left the store buffer.
    """
    while records and records[-1][1] == 0x0000006F:
        records.pop()
    return records


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--count', type=int, default=32)
    parser.add_argument('--seed', type=int, default=1)
    parser.add_argument('--jobs', type=int, default=8)
    parser.add_argument('--gate', action='store_true')
    options = parser.parse_args()

    folder = sim_flow.build_rtl('random_rtl')
    names = [f'seed{seed}' for seed in range(options.seed, options.seed + options.count)]
    for name in names:
        (folder / f'{name}.S').write_text(generate(int(name[4:])), encoding='ascii', newline='\n')
    (folder / 'build.sh').write_text(BUILD_SCRIPT, encoding='ascii', newline='\n')
    command = ['bash', 'build.sh', '.']
    if sim_flow.os.name == 'nt':
        command = ['wsl.exe', '--distribution', 'Ubuntu', '--cd', str(folder), '--', *command]
    subprocess.run(command, cwd=folder, check=True, timeout=600)

    tests = []
    for name in names:
        segments, symbols = sim_flow.read_elf(folder / f'{name}.elf')
        sim_flow.write_image(folder / f'{name}.hex', segments)
        tests.append((name, [f'IMAGE={(folder / name).as_posix()}.hex', f'TOHOST={symbols["tohost"]:x}',
                             f'TRACE={(folder / name).as_posix()}.trace', f'DUMP={(folder / name).as_posix()}.dump', 'MAX_CYCLES=500000']))
    results = sim_flow.run_tests(folder, tests, options.jobs)

    failed = total = 0
    for name in names:
        expected = drop_final_loop(sail_trace(folder / f'{name}.sail'))
        actual = drop_final_loop(rtl_trace(folder / f'{name}.trace'))
        # The RTL stops as soon as tohost is written; Sail runs a little longer.
        count = min(len(expected), len(actual))
        mismatch = next((i for i in range(count) if expected[i] != actual[i]), None)
        passed = results[name][0] == 'PASS' and expected == actual
        failed += not passed
        total += count
        print(f'{"PASS" if passed else "FAIL"} {name}: {count} instructions, {results[name][0]}')
        if mismatch is not None:
            for index in range(max(0, mismatch - 4), mismatch + 1):
                show = lambda r: f'{r[0]:08x} {r[1]:08x} x{r[2]}={r[3]:08x}'
                print(f'    sail {show(expected[index])}   rtl {show(actual[index])}')
        elif not passed:
            print(f'    sail committed {len(expected)}, rtl committed {len(actual)}')
    print(f'\n{len(names) - failed}/{len(names)} programs match Sail ({total} instructions compared)')

    if options.gate:
        gate = sim_flow.build_gate('random_gate')
        tests = [(name, [arg.replace(f'{name}.dump', f'{name}.gate_dump') for arg in args if not arg.startswith('TRACE')])
                 for name, args in tests]
        results = sim_flow.run_tests(gate, tests, options.jobs)
        gate_failed = 0
        for name in names:
            same = results[name][0] == 'PASS' and \
                (folder / f'{name}.dump').read_bytes() == (folder / f'{name}.gate_dump').read_bytes()
            gate_failed += not same
            print(f'{"PASS" if same else "FAIL"} {name}: netlist {results[name][0]}')
        print(f'\n{len(names) - gate_failed}/{len(names)} programs leave the same memory on the netlist')
        failed += gate_failed
    sys.exit(1 if failed else 0)


if __name__ == '__main__':
    main()
