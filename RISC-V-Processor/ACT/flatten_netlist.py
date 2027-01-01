"""
Flatten a hierarchical Vivado timing netlist and its SDF file into one module.

xsim 2025.1 reports a successful annotation but applies wrong INTERCONNECT
delays to cells below the top level: a load can get no delay, or the delay of
another load of the same net. In a flat netlist every single-bit pin gets its
own delay. Pins of a bus port (block RAM addresses and data, CARRY8, DSP) still
get none, so each of them is driven through a WIRE_DELAY cell with the SDF value.
Cells, parameters, connections and delay values are not changed.
"""

import re

WIRE_DELAY = '''module WIRE_DELAY(input in, output reg out);
  parameter DELAY = 0;
  initial forever begin
    out <= #(DELAY) in;
    @(in);
  end
endmodule
'''

ID = r'(?:\\\S+\s|[A-Za-z_][\w$]*)'


def split(text):
    """Split at the commas that are outside brackets and escaped names."""
    items, depth, item, escaped = [], 0, '', False
    for char in text:
        if escaped:
            escaped = not char.isspace()
        elif char == '\\':
            escaped = True
        elif char in '([{':
            depth += 1
        elif char in ')]}':
            depth -= 1
        elif char == ',' and depth == 0:
            items.append(item)
            item = ''
            continue
        item += char
    return items + [item] if item.strip() else items


def parse_module(body):
    """Return (vectors, port directions, instances, assignments) of a module body."""
    vectors, directions, instances = {}, {}, []
    for kind, msb, lsb, names in re.findall(r'^\s*(input|output|inout|wire)\s*(?:\[(\d+):(\d+)\])?\s*([^;]*);', body, re.M):
        for name in map(str.strip, split(names)):
            vectors[name] = (int(msb), int(lsb)) if msb else None
            if kind != 'wire':
                directions[name] = kind
    pattern = r'^  ([A-Za-z_]\w*)\s*(?:#\s*\((.*?)\)\s*\n\s*)?(' + ID + r')\s*\n?\s*\((\..*?)\);'
    for kind, parameters, name, ports in re.findall(pattern, body, re.M | re.S):
        if kind in ('assign', 'wire', 'input', 'output', 'inout'):
            continue
        connections = []
        for port in split(ports):
            match = re.match(r'\s*\.(\\\S+\s|[\w$]+)\s*\((.*)\)\s*$', port, re.S)
            connections.append((match[1].strip(), match[2].strip()))
        instances.append((kind, parameters, name.strip(), connections))
    return vectors, directions, instances, re.findall(r'^\s*assign\s+(.*?)\s*=\s*(.*?);', body, re.M | re.S)


def expand(expression, vectors):
    """Return the bits of a net expression, MSB first; constants are '0' or '1' strings."""
    expression = expression.strip()
    if not expression:
        return []
    if expression[0] == '{':
        return [bit for part in split(expression[1:expression.rindex('}')]) for bit in expand(part, vectors)]
    constant = re.fullmatch(r"(\d+)'([bh])([0-9A-Fa-f]+)", expression)
    if constant:
        return list(f'{int(constant[3], 2 if constant[2] == "b" else 16):0{int(constant[1])}b}')
    if expression[0] == '\\':
        name, _, select = expression.partition(' ')
    else:
        name = re.match(r'[\w$]+', expression)[0]
        select = expression[len(name):]
    select = re.match(r'\s*\[(\d+)(?::(\d+))?\]', select)
    if select:
        first, last = int(select[1]), int(select[2] or select[1])
    elif vectors[name]:
        first, last = vectors[name]
    else:
        first = last = 0
    return [(name, bit) for bit in range(first, last + (1 if last >= first else -1), 1 if last >= first else -1)]


class Flattener:
    def __init__(self, netlist, top):
        netlist = re.sub(r'\(\*.*?\*\)|//[^\n]*', '', netlist, flags=re.S)
        bodies = dict(re.findall(r'^module\s+(\S+)\s*(.*?)^endmodule', netlist, re.M | re.S))
        self.modules = {name: parse_module(body) for name, body in bodies.items() if name != 'glbl'}
        self.top, self.parent, self.cells, self.numbers = top, {}, [], {}
        self.walk(top, '')

    def find(self, net):
        while self.parent.get(net, net) != net:
            self.parent[net] = self.parent.get(self.parent[net], self.parent[net])
            net = self.parent[net]
        return net

    def join(self, left, right):
        left, right = self.find(left), self.find(right)
        if left in ('0', '1'):
            left, right = right, left
        if left != right:
            if left in ('0', '1'):
                raise SystemExit('a net is tied to both constants')
            self.parent[left] = right

    def bits(self, path, expression, vectors):
        return [bit if isinstance(bit, str) else (path, *bit) for bit in expand(expression, vectors)]

    def walk(self, module, path):
        vectors, _, instances, assignments = self.modules[module]
        for left, right in assignments:
            pairs = self.bits(path, left, vectors), self.bits(path, right, vectors)
            if len(pairs[0]) != len(pairs[1]):
                raise SystemExit(f'width mismatch in an assignment of {module}')
            for left_bit, right_bit in zip(*pairs):
                self.join(left_bit, right_bit)
        for kind, parameters, name, ports in instances:
            full = path + name.lstrip('\\')
            if kind in self.modules:
                inner = self.modules[kind][0]
                for port, net in ports:
                    pairs = self.bits(full + '/', port, inner), self.bits(path, net, vectors)
                    if net and len(pairs[0]) != len(pairs[1]):
                        raise SystemExit(f'width mismatch at {full}.{port}')
                    for left_bit, right_bit in zip(*pairs):
                        self.join(left_bit, right_bit)
                self.walk(kind, full + '/')
            else:
                self.cells.append((kind, parameters, full, [(port, self.bits(path, net, vectors)) for port, net in ports]))

    def net(self, bit):
        """Return the flat name of a net bit."""
        root = self.find(bit)
        if root in ('0', '1'):
            return f"1'b{root}"
        return f'n{self.numbers.setdefault(root, len(self.numbers))}'

    def bus(self, path, name):
        """Return a flat concatenation for a net of the original hierarchy."""
        module = self.top
        for part in filter(None, path.split('/')):
            module = next(kind for kind, _, instance, _ in self.modules[module][2] if instance.lstrip('\\') == part)
        return '{' + ', '.join(f'u_dut.{self.net(bit)}' for bit in self.bits(path, name, self.modules[module][0])) + '}'

    def check(self, interconnects):
        """Both ends of every SDF interconnect must be on the same flat net."""
        pins = {}
        for _, _, name, ports in self.cells:
            for port, bits in ports:
                for index, bit in enumerate(reversed(bits)):
                    pins[f'{name}/{port}', index if len(bits) > 1 else None] = self.find(bit)
        for source, load in interconnects:
            ends = []
            for pin in (source, load):
                match = re.fullmatch(r'(.*/\w+?)(?:\[(\d+)\])?', pin.replace('\\', ''))
                ends.append(pins.get((match[1], int(match[2]) if match[2] else None)) if match else None)
            if ends[0] is None or ends[0] != ends[1]:
                raise SystemExit(f'flat netlist does not match the SDF at {source} -> {load}')
        return len(interconnects)


def flat(name):
    # The SDF file escapes a slash that belongs to the cell name itself.
    return name.replace('\\/', '__').replace('/', '__')


def bus_delays(sdf):
    """Return {(cell, port, bit): delay} for the bus pins with a maximum delay above zero."""
    delays = {}
    pattern = r'\(INTERCONNECT \S+ (\S+)/(\w+)\[(\d+)\] \(([^)]*)\) \(([^)]*)\)\)'
    for cell, port, bit, rise, fall in re.findall(pattern, sdf):
        if rise != fall:
            raise SystemExit(f'different rise and fall delays at {cell}/{port}[{bit}]')
        delay = float(rise.split(':')[-1])
        if delay:
            delays[cell.replace('\\', ''), port, int(bit)] = delay
    if not delays:
        raise SystemExit('no bus pin delays in the SDF file')
    return delays


def flatten(netlist_path, sdf_path, folder, top):
    """Write netlist.v and netlist.sdf in the folder and return the Flattener."""
    text = netlist_path.read_text(encoding='utf-8')
    design = Flattener(text, top)
    sdf = sdf_path.read_text(encoding='utf-8')
    count = design.check(re.findall(r'\(INTERCONNECT (\S+) (\S+) ', sdf))

    if len({flat(cell[2]) for cell in design.cells}) != len(design.cells):
        raise SystemExit('two cells get the same flat name')

    vectors, directions, _, _ = design.modules[top]
    lines = []
    delays = bus_delays(sdf)
    delayed = []

    def pin(name, port, index, bit):
        """Return the net at a load pin, behind its own delay cell if it needs one."""
        delay = delays.pop((name.replace('\\', ''), port, index), None)
        if delay is None:
            return design.net(bit)
        delayed.append(f'  wire d{len(delayed)};\n  WIRE_DELAY #(.DELAY({delay})) \\delay{len(delayed)} '
                       f'(.in({design.net(bit)}), .out(d{len(delayed)}));\n')
        return f'd{len(delayed) - 1}'

    for kind, parameters, name, ports in design.cells:
        connections = []
        for port, bits in ports:
            nets = [pin(name, port, len(bits) - 1 - position, bit) for position, bit in enumerate(bits)]
            connections.append(f'.{port}({{{", ".join(nets)}}})' if bits else f'.{port}()')
        connections = ', '.join(connections)
        lines.append(f'  {kind} {f"#({parameters}) " if parameters else ""}\\{flat(name)} ({connections});\n')
    if delays:
        raise SystemExit(f'{len(delays)} bus pin delays have no pin in the netlist')
    ports = []
    for name, direction in directions.items():
        size = f'[{vectors[name][0]}:{vectors[name][1]}] ' if vectors[name] else ''
        ports.append(f'{direction} {size}{name}')
        nets = '{' + ', '.join(map(design.net, design.bits('', name, vectors))) + '}'
        lines.append(f'  assign {nets} = {name};\n' if direction == 'input' else f'  assign {name} = {nets};\n')
    wires = ''.join(f'  wire n{number};\n' for number in range(len(design.numbers)))
    glbl = re.search(r'^module glbl\b.*?^endmodule\n', text, re.M | re.S)[0]
    (folder / 'netlist.v').write_text(
        f'`timescale 1ps/1ps\nmodule {top}({", ".join(ports)});\n{wires}{"".join(delayed)}{"".join(lines)}'
        f'  initial $sdf_annotate("netlist.sdf",,,,"tool_control");\nendmodule\n{WIRE_DELAY}{glbl}', encoding='utf-8')

    # The delay cells replace these entries.
    sdf = re.sub(r'[^\n]*\(INTERCONNECT \S+ \S+\[\d+\] [^\n]*\n', '', sdf)
    sdf = re.sub(r'\(INSTANCE (\S+)\)', lambda match: f'(INSTANCE {flat(match[1])})', sdf)

    def rename(match):
        ends = []
        for pin in match.groups():
            cell, _, port = pin.rpartition('/')
            ends.append(f'{flat(cell)}/{port}')
        return f'(INTERCONNECT {ends[0]} {ends[1]} '
    (folder / 'netlist.sdf').write_text(re.sub(r'\(INTERCONNECT (\S+) (\S+) ', rename, sdf), encoding='utf-8')
    print(f'flattened {len(design.cells)} cells, {count} SDF interconnects match, {len(delayed)} bus pin delays')
    return design
