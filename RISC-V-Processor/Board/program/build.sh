#!/usr/bin/env bash
# Build program_<bank>.hex for the board, one file per 64 KiB memory bank. Run inside WSL/Linux: bash Board/program/build.sh
set -euo pipefail

export PATH="${ACT_HOME:-$HOME/act4}/gcc/bin:$PATH"
cd "$(dirname "${BASH_SOURCE[0]}")"
output=../../build/board_program
mkdir -p "$output"

riscv32-unknown-elf-gcc -march=rv32im_zicsr -mabi=ilp32 -O2 -Wall -Wextra -ffreestanding -nostdlib \
    -T link.ld start.S main.c -lgcc -o "$output/program.elf"
riscv32-unknown-elf-objcopy -O binary "$output/program.elf" "$output/program.bin"
python3 - "$output/program.bin" <<'EOF'
import sys

BANK_BYTES = 65536
data = open(sys.argv[1], 'rb').read()
for bank in range(3):
    part = data[bank * BANK_BYTES:(bank + 1) * BANK_BYTES] or bytes(4)
    part += bytes(-len(part) % 4)
    with open(f'program_{bank}.hex', 'w', newline='\n') as image:
        for i in range(0, len(part), 4):
            image.write(f'{int.from_bytes(part[i:i + 4], "little"):08x}\n')
EOF
riscv32-unknown-elf-size "$output/program.elf"
