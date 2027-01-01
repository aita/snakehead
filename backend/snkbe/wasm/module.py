# SPDX-License-Identifier: MIT
"""A MIR module to a WebAssembly module's bytes.

Memory, from address 1024: the stack, which grows down, so one that is too deep leaves the memory
and traps instead of running over data; the globals with a value; the globals of zeros, which take
no room in the file; the heap, from the exported `__heap_base`. Address 0 to 1023 is nobody's.

With `Options.shared` the module takes its memory, table and stack pointer from another module
(W2: the program beside `runtime.wasm`), and its data and its functions' addresses start where the
options say.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Final

from snkbe.bits import float_bits
from snkbe.ir import (
    FloatConst,
    Function,
    Global,
    Group,
    Init,
    IntConst,
    Module,
    Operand,
    Sig,
    Sym,
    Text,
    Zero,
)
from snkbe.layout import Array, Layout, Layouts, Leaf, MirError, Named, round_up
from snkbe.expand import ERASE, EXPAND
from snkbe.lower import lowering
from snkbe.passes import Pass, run_passes
from snkbe.reducible import REDUCIBLE
from snkbe.split import SPLIT_SWITCH
from snkbe.table import Table
from snkbe.ty import CODE, DATA
from snkbe.wasm import encode as w
from snkbe.wasm.encode import put_name, put_s, put_section, put_sized, put_u, value_type
from snkbe.wasm.function import Body, Names, Writer, native, sig_key

NOBODY: Final = 1024  # the lowest address of any object
PAGE = 65536


@dataclass
class Options:
    imports_from: str = "env"
    stack: int = 65536
    heap_pages: int = 16  # past the globals
    shared: bool = False
    data_at: int = NOBODY  # where the globals start, if shared
    table_at: int = 1  # 0 is the null function pointer
    table_room: int = 0  # places in the table for the modules that share it
    names: bool = True  # the name section


@dataclass
class Output:
    data: bytes
    lines: list[tuple[int, int]] = field(default_factory=list)  # offset in the file, source line


def passes() -> list[Pass]:
    return [EXPAND, ERASE, lowering(native), REDUCIBLE, SPLIT_SWITCH]


def addresses_taken(m: Module) -> list[str]:
    """The functions whose address the module uses, in the order they are declared."""
    taken: dict[str, bool] = {}

    def see(o: Operand | Init) -> None:
        if isinstance(o, Sym) and o.type.name == CODE:
            taken[o.name] = True
        elif isinstance(o, Group):
            for item in o.items:
                see(item)

    for g in m.globals:
        if g.init is not None:
            see(g.init)
    for f in m.functions:
        for b in f.blocks:
            for inst in b.insts:
                for a in inst.args:
                    see(a)
                for t in inst.targets:
                    for a in t.args:
                        see(a)
    return [f.name for f in m.functions if f.name in taken]


class ModuleWriter:
    def __init__(self, module: Module, table: Table, options: Options) -> None:
        self.m = module
        self.table = table
        self.options = options
        self.layouts: Layouts = module.layouts()
        self.types: list[Sig] = []
        self.names = Names({}, {}, {}, {}, {})

    def type_index(self, sig: Sig) -> int:
        key = sig_key(sig)
        if key not in self.names.types:
            self.names.types[key] = len(self.types)
            self.types.append(sig)
        return self.names.types[key]

    def check(self) -> None:
        d = self.m.data
        if d.unit != 8 or d.endian != "little" or d.logical:
            raise MirError("wasm32 has 8-bit bytes, little-endian, and raw pointers")
        for space in d.ptrs:
            if space not in [DATA, CODE]:
                raise MirError(f"wasm32 has no address space '{space}'")
            if d.ptrs[space] != 32:
                raise MirError("a pointer of wasm32 has 32 bits")

    # ---- data

    def place_globals(self) -> tuple[list[tuple[int, Global]], int]:
        """Those with a value before those of zeros; and where they end."""
        at = self.options.data_at if self.options.shared else NOBODY + self.options.stack
        filled: list[tuple[int, Global]] = []
        own = [g for g in self.m.globals if g.init is not None]
        for zeros in [False, True]:
            for g in own:
                if isinstance(g.init, Zero) != zeros:
                    continue
                p = self.layouts.place(g.layout)
                at = round_up(at, p.align)
                self.names.globals[g.name] = at
                if not zeros:
                    filled.append((at, g))
                at += p.size
        return filled, at

    def fill(self, out: bytearray, at: int, init: Init, lay: Layout) -> None:
        match init:
            case Zero():
                pass
            case Text(data):
                out[at : at + len(data)] = data
            case Group(items):
                for i in range(len(items)):
                    if isinstance(lay, Array):
                        size = self.layouts.place(lay.element).size
                        self.fill(out, at + i * size, items[i], lay.element)
                    elif isinstance(lay, Named):
                        f = self.layouts.structs[lay.name].fields[i]
                        self.fill(out, at + self.layouts.offset(lay, f.name), items[i], f.layout)
            case IntConst(_, n):
                self.put(out, at, n, lay)
            case FloatConst(t, x):
                self.put(out, at, float_bits(x, t.bits), lay)
            case Sym(name, t):
                where = self.names.table if t.name == CODE else self.names.globals
                if name not in where:
                    raise MirError(f"an imported global's address (${name}) in a global's value")
                self.put(out, at, where[name], lay)

    def put(self, out: bytearray, at: int, n: int, lay: Layout) -> None:
        assert isinstance(lay, Leaf)
        for i in range(self.layouts.data.size(lay.type)):
            out[at + i] = (n >> (8 * i)) & 0xFF

    # ---- sections

    def write(self) -> Output:
        self.check()
        o = self.options
        m = self.m
        imported = [f for f in m.functions if not f.blocks]
        own = [f for f in m.functions if f.blocks]
        for f in imported + own:
            self.names.functions[f.name] = len(self.names.functions)
            self.type_index(f.sig())
        for f in own:
            for b in f.blocks:
                for inst in b.insts:
                    if inst.sig is not None:
                        self.type_index(inst.sig)
        taken = addresses_taken(m)
        for name in taken:
            self.names.table[name] = o.table_at + len(self.names.table)
        filled, end = self.place_globals()
        heap = round_up(end, 16)

        imports = bytearray()
        count = 0
        for f in imported:
            self.put_import(imports, f.name, 0)
            put_u(imports, self.type_index(f.sig()))
            count += 1
        globals_in = 0
        if o.shared:
            self.put_import(imports, "__stack_pointer", 3)
            imports.extend([w.I32, 1])
            self.put_import(imports, "memory", 2)
            imports.extend([0, 1])
            self.put_import(imports, "table", 1)
            imports.extend([w.FUNCREF, 0, 0])
            count += 3
            globals_in = 1
        for g in m.globals:
            if g.init is None:
                self.put_import(imports, g.name, 3)
                imports.extend([w.I32, 0])
                self.names.imported[g.name] = globals_in
                globals_in += 1
                count += 1
        self.names.stack = 0 if o.shared else globals_in

        # the globals of the module's own: the stack pointer, the heap's start, exported addresses
        globals_ = bytearray()
        own_globals = 0
        exports = bytearray()
        exported = 0
        if not o.shared:
            globals_.extend([w.I32, 1, w.I32_CONST])
            put_s(globals_, NOBODY + o.stack)
            globals_.append(w.END)
            own_globals += 1
            self.put_export(exports, "memory", 2, 0)
            self.put_export(exports, "table", 1, 0)
            self.put_export(exports, "__stack_pointer", 3, self.names.stack)
            exported += 3
        shown: list[tuple[str, int]] = [("__heap_base", heap)]
        for g in m.globals:
            if g.linkage == "export":
                shown.append((g.name, self.names.globals[g.name]))
        for name, address in shown:
            globals_.extend([w.I32, 0, w.I32_CONST])
            put_s(globals_, address)
            globals_.append(w.END)
            self.put_export(exports, name, 3, globals_in + own_globals)
            own_globals += 1
            exported += 1
        for f in own:
            if f.linkage == "export":
                self.put_export(exports, f.name, 0, self.names.functions[f.name])
                exported += 1

        bodies: list[Body] = []
        for f in own:
            bodies.append(Writer(f, self.layouts, self.table, self.names).write())

        out = bytearray(b"\0asm\1\0\0\0")
        types = bytearray()
        for sig in self.types:
            types.append(0x60)
            for side in [sig.params, sig.results]:
                put_u(types, len(side))
                types.extend([value_type(t) for t in side])
        put_section(out, 1, len(self.types), types)
        put_section(out, 2, count, imports)
        indexes = bytearray()
        for f in own:
            put_u(indexes, self.type_index(f.sig()))
        put_section(out, 3, len(own), indexes)
        if not o.shared:
            tables = bytearray([w.FUNCREF, 0])
            put_u(tables, o.table_at + len(taken) + o.table_room)
            put_section(out, 4, 1, tables)
            memory = bytearray([0])
            put_u(memory, round_up(heap, PAGE) // PAGE + o.heap_pages)
            put_section(out, 5, 1, memory)
        put_section(out, 6, own_globals, globals_)
        put_section(out, 7, exported, exports)
        if taken:
            elements = bytearray([0, w.I32_CONST])
            put_s(elements, o.table_at)
            elements.append(w.END)
            put_u(elements, len(taken))
            for name in taken:
                put_u(elements, self.names.functions[name])
            put_section(out, 9, 1, elements)
        lines = self.put_code(out, bodies)
        segments = bytearray()
        for at, g in filled:
            assert g.init is not None
            image = bytearray(self.layouts.place(g.layout).size)
            self.fill(image, 0, g.init, g.layout)
            segments.extend([0, w.I32_CONST])
            put_s(segments, at)
            segments.append(w.END)
            put_sized(segments, image)
        put_section(out, 11, len(filled), segments)
        if o.names:
            self.put_names(out, imported + own)
        return Output(bytes(out), lines)

    def put_import(self, out: bytearray, name: str, kind: int) -> None:
        put_name(out, self.options.imports_from)
        put_name(out, name)
        out.append(kind)

    def put_export(self, out: bytearray, name: str, kind: int, index: int) -> None:
        put_name(out, name)
        out.append(kind)
        put_u(out, index)

    def put_code(self, out: bytearray, bodies: list[Body]) -> list[tuple[int, int]]:
        """The code section, and each instruction's place in the file by its source line."""
        code = bytearray()
        put_u(code, len(bodies))
        lines: list[tuple[int, int]] = []
        for b in bodies:
            put_u(code, len(b.code))
            for at, line in b.lines:
                lines.append((len(code) + at, line))
            code.extend(b.code)
        if not bodies:
            return []
        out.append(10)
        put_u(out, len(code))
        start = len(out)
        out.extend(code)
        return [(start + at, line) for at, line in lines]

    def put_names(self, out: bytearray, functions: list[Function]) -> None:
        inner = bytearray()
        put_u(inner, len(functions))
        for f in functions:
            put_u(inner, self.names.functions[f.name])
            put_name(inner, f.name)
        body = bytearray()
        put_name(body, "name")
        body.append(1)
        put_sized(body, inner)
        out.append(0)
        put_sized(out, body)


def write_wasm(
    module: Module, table: Table, options: Options | None = None, check: bool = False
) -> Output:
    """Lowers the module in place, then writes it."""
    run_passes(module, table, passes(), check)
    return ModuleWriter(module, table, options if options is not None else Options()).write()

