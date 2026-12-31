#!/usr/bin/env bash
# Build the self-checking ACT 4.0 ELFs for this core. Run inside WSL/Linux:
#   bash ACT/build_elfs.sh
#
# ACT_HOME holds the tools (default ~/act4):
#   riscv-arch-test/  github.com/riscv/riscv-arch-test, branch act4
#   tools/bin/        uv and sail_riscv_sim 0.17.1
#   gcc/bin/          riscv32-unknown-elf-gcc 15 or later
set -euo pipefail

ACT_HOME="${ACT_HOME:-$HOME/act4}"
CORE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUTPUT_DIR="$CORE_DIR/../build/act_elfs"

export PATH="$ACT_HOME/tools/bin:$ACT_HOME/gcc/bin:$PATH"
export CONFIG_FILES="$CORE_DIR/rv32im/test_config.yaml"
export WORKDIR="$ACT_HOME/work"
export EXTENSIONS="${EXTENSIONS:-I,M,Zicsr,Zicntr,Zifencei,Sm,Exceptions}"

make -C "$ACT_HOME/riscv-arch-test" --no-print-directory -j"${JOBS:-8}" elfs

rm -rf "$OUTPUT_DIR"
mkdir -p "$OUTPUT_DIR"
cp -r "$WORKDIR/rv32im/elfs/." "$OUTPUT_DIR/"
echo "$(find "$OUTPUT_DIR" -name '*.elf' | wc -l) ELFs copied to $OUTPUT_DIR"
