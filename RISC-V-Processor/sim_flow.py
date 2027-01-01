#!/usr/bin/env python3
"""Shared Vivado simulator (xsim) helpers for the processor regressions."""

import glob
import os
import re
import shutil
import struct
import subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from queue import Queue

ROOT = Path(__file__).resolve().parent
REPO = ROOT.parent
RTL = ROOT / 'RTL'
BUILD = ROOT / 'build'

# Packages must be compiled before the modules that import them.
RTL_SOURCES = [
    REPO / 'ip/AXI4/01_RTL/AXI4_PKG.sv',
    RTL / 'CPU_PKG.sv',
    REPO / 'ip/AXI4/01_RTL/AXI4_Bus.sv',
    REPO / 'ip/CACHE/01_RTL/I_Cache.sv',
    REPO / 'ip/CACHE/01_RTL/Store_Buffer.sv',
    REPO / 'ip/CACHE/01_RTL/D_Cache.sv',
] + sorted(p for p in RTL.glob('*.*v') if p.name != 'CPU_PKG.sv')
TESTBENCH = ROOT / 'Testbench/RISCV_PROCESSOR_tb.sv'


def vivado_bin():
    """Return the newest installed Vivado bin folder, or the one in VIVADO_BIN."""
    if os.environ.get('VIVADO_BIN'):
        return Path(os.environ['VIVADO_BIN'])
    found = shutil.which('vivado')
    if found:
        return Path(found).parent
    for pattern in ('C:/Xilinx/*/Vivado/bin', 'C:/Xilinx/Vivado/*/bin'):
        matches = sorted(glob.glob(pattern), reverse=True)
        if matches:
            return Path(matches[0])
    raise SystemExit('Vivado not found: add it to PATH or set VIVADO_BIN')


def tool(name, args, cwd, timeout=900):
    """Run one Vivado tool and stop on any reported error."""
    suffix = '.bat' if os.name == 'nt' else ''
    if any('=' in str(arg) for arg in args):
        # cmd.exe splits batch-file arguments at '=', so pass them in a file.
        option_file = Path(cwd) / f'{name}.args'
        option_file.write_text('\n'.join(map(str, args)) + '\n', encoding='utf-8')
        args = ['-f', option_file.name]
    process = subprocess.Popen([str(vivado_bin() / (name + suffix)), *map(str, args)], cwd=cwd, text=True,
                               errors='replace', stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    try:
        output, _ = process.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        # The batch file starts the real tool, which survives a plain kill.
        if os.name == 'nt':
            subprocess.run(['taskkill', '/F', '/T', '/PID', str(process.pid)], capture_output=True)
        process.kill()
        process.communicate()
        raise
    errors = [line for line in output.splitlines() if line.startswith('ERROR')]
    if process.returncode or errors:
        raise SystemExit(f'{name} failed:\n' + '\n'.join(errors or output.splitlines()[-20:]))
    return output


def build_rtl(name, mem_depth=49152, reset_vector=0):
    """Compile the RTL and testbench into a snapshot folder."""
    folder = BUILD / name
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    tool('xvlog', ['-sv', '-i', RTL, *RTL_SOURCES, TESTBENCH], folder)
    # Without debug visibility, xsim 2025.1 leaves the D_AW_READY port at X
    # even though its driver is 1, so the option is required for correct results.
    tool('xelab', ['RISCV_PROCESSOR_tb', '-s', 'snap', '--debug', 'typical', '-timescale', '1ns/1ps',
                   '-generic_top', f'MEM_DEPTH={mem_depth}',
                   '-generic_top', f"RESET_VECTOR=32'h{reset_vector:08x}"], folder)
    return folder


def build_gate(name, implementation='impl'):
    """Compile the post-implementation netlist and testbench into a snapshot folder.

    The memory module is replaced by its RTL so that each test can load its own
    image; everything else, including the caches, is the implemented netlist.
    """
    folder = BUILD / name
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    netlist = (BUILD / implementation / 'RISCV_PROCESSOR_funcsim.v').read_text(encoding='utf-8')
    netlist, removed = re.subn(r'^(\(\*[^\n]*\*\)\s*)*module Unified_BRAM\b.*?^endmodule\n', '', netlist, flags=re.M | re.S)
    if removed != 1:
        raise SystemExit('Unified_BRAM was not found in the netlist')
    (folder / 'netlist.v').write_text(netlist, encoding='utf-8')
    tool('xvlog', ['-sv', '-d', 'GATE', '-i', RTL, 'netlist.v', RTL / 'Unified_BRAM.sv', TESTBENCH], folder)
    tool('xelab', ['RISCV_PROCESSOR_tb', 'glbl', '-s', 'snap', '--debug', 'typical', '-timescale', '1ns/1ps',
                   '-L', 'unisims_ver'], folder)
    return folder


def run_tests(folder, tests, jobs=8, timeout=1800):
    """Run (name, plusargs) tests in parallel and return {name: (status, log)}."""
    jobs = max(1, min(jobs, len(tests)))
    workers = Queue()
    for index in range(jobs):
        # Each worker owns a snapshot copy because xsim writes into its folder.
        worker = folder / f'worker{index}'
        shutil.rmtree(worker, ignore_errors=True)
        shutil.copytree(folder / 'xsim.dir/snap', worker / 'xsim.dir/snap')
        workers.put(worker)

    def run(test):
        name, plusargs = test
        worker = workers.get()
        try:
            args = ['snap', '-R']
            for plusarg in plusargs:
                args += ['-testplusarg', plusarg]
            log = tool('xsim', args, worker, timeout)
        except subprocess.TimeoutExpired:
            log = '[RESULT] HOST_TIMEOUT'
        except SystemExit as error:
            log = str(error)
        finally:
            workers.put(worker)
        match = re.search(r'^\[RESULT\] (\w+)', log, re.M)
        status = match.group(1) if match else 'NO_RESULT'
        if re.search(r'^(Fatal|Error):', log, re.M):
            status = 'ASSERTION'
        (folder / f'{name}.log').write_text(log, encoding='utf-8')
        return name, (status, log)

    with ThreadPoolExecutor(jobs) as pool:
        return dict(pool.map(run, tests))


def write_image(path, segments):
    """Write {byte address: bytes} segments as a word-addressed readmemh image."""
    with open(path, 'w', encoding='ascii') as image:
        for address, data in sorted(segments.items()):
            assert address % 4 == 0, 'segments must be word aligned'
            data = bytes(data) + bytes(-len(data) % 4)
            image.write(f'@{address // 4:x}\n')
            for (word,) in struct.iter_unpack('<I', data):
                image.write(f'{word:08x}\n')


def read_elf(path):
    """Return (loadable segments, symbol table) of a 32-bit little-endian ELF."""
    blob = Path(path).read_bytes()
    assert blob[:6] == b'\x7fELF\x01\x01', f'{path} is not a 32-bit little-endian ELF'
    phoff, shoff = struct.unpack_from('<II', blob, 28)
    phentsize, phnum, shentsize, shnum = struct.unpack_from('<4H', blob, 42)
    segments = {}
    for index in range(phnum):
        kind, offset, _, paddr, filesz = struct.unpack_from('<5I', blob, phoff + index * phentsize)
        if kind == 1 and filesz:
            segments[paddr] = blob[offset:offset + filesz]
    sections = [struct.unpack_from('<10I', blob, shoff + i * shentsize) for i in range(shnum)]
    symbols = {}
    for section in sections:
        if section[1] != 2:
            continue
        strings = sections[section[6]][4]
        for offset in range(section[4], section[4] + section[5], 16):
            name, value = struct.unpack_from('<II', blob, offset)
            end = blob.index(b'\0', strings + name)
            symbols[blob[strings + name:end].decode()] = value
    return segments, symbols
