# SPDX-License-Identifier: MIT
"""The interpreter: MIR's meaning (D6). What it runs is what a verified module means.

Requires a verified module. Every instruction's own meaning is its table entry's; here are only
the walk from block to block, calls, globals, and the report of where the program was when it did
what is undefined. Calls keep a stack of their own.
"""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass, replace

from snkbe.expand import Linker
from snkbe.ir import (
    Block,
    FloatConst,
    Function,
    Group,
    Init,
    Inst,
    IntConst,
    Module,
    Operand,
    Sym,
    Text,
    Value,
    Zero,
)
from snkbe.layout import Array, Layout, Leaf, MirError, Named
from snkbe.machine import Machine, OutOfFuel, Ptr, Scalar, Trap, Undefined
from snkbe.printer import Printer
from snkbe.table import Table, ptr_of
from snkbe.ty import Type, is_ptr

Host = Callable[[Machine, list[Scalar]], list[Scalar]]


@dataclass
class Frame:
    fn: Function
    block: Block
    at: int
    values: dict[str, Scalar]
    slots: list[Ptr]


def link(linker: Linker) -> None:
    """Finds every op the program uses, and brings what they need."""
    todo = list(linker.module.functions)
    k = 0
    while k < len(todo):
        fn = todo[k]
        k += 1
        before = len(linker.module.functions)
        for b in fn.blocks:
            for inst in b.insts:
                op = linker.table.get(inst.op).op
                if op is not None:
                    have = len(linker.bodies)
                    body = linker.body(op, inst)
                    if len(linker.bodies) > have:
                        todo.append(body)
        todo += linker.module.functions[before:]


class Interpreter:
    def __init__(self, module: Module, table: Table, hosts: dict[str, Host]) -> None:
        # an op runs as a call of its body: the bodies are added, to a module of the interpreter's own
        module = replace(module, structs=list(module.structs), globals=list(module.globals), functions=list(module.functions))
        self.linker = Linker(module, table)
        link(self.linker)
        self.module = module
        self.table = table
        self.hosts = hosts
        self.machine = Machine(module.layouts())
        self.fuel = 10_000_000
        self.depth = 10_000
        self.stack: list[Frame] = []
        self.functions: dict[str, Function] = {}
        self.blocks: dict[str, dict[str, Block]] = {}
        self.machine.call = self.enter
        for f in module.functions:
            self.functions[f.name] = f
            self.machine.add_function(f.name)
        for f in module.functions + list(self.linker.bodies.values()):
            self.blocks[f.name] = {}
            for b in f.blocks:
                self.blocks[f.name][b.name] = b
        self.globals()

    def globals(self) -> None:
        m = self.machine
        places: list[Ptr] = []
        for g in self.module.globals:
            if g.init is None:
                raise MirError(f"{g.name} is imported: the interpreter runs whole programs")
            size = m.layouts.place(g.layout)
            p = m.allocate(f"{g.name}", g.space, size.size, size.align, True)
            m.symbols[g.name] = p
            places.append(p)
        for i in range(len(places)):
            g = self.module.globals[i]
            assert g.init is not None
            m.fill(places[i], 0, m.allocs[places[i].alloc].size)
            self.write(g.init, g.layout, places[i], g.space)
            m.allocs[places[i].alloc].writable = not g.const

    def write(self, init: Init, lay: Layout, at: Ptr, space: str) -> None:
        m = self.machine
        match init:
            case Zero():
                pass
            case Text(data):
                m.write_cells(m.allocs[at.alloc], at.addr - m.allocs[at.alloc].base, list(data))
            case Group(items):
                for i in range(len(items)):
                    if isinstance(lay, Array):
                        size = m.layouts.place(lay.element).size
                        self.write(items[i], lay.element, m.move(at, space, i * size), space)
                    elif isinstance(lay, Named):
                        f = m.layouts.structs[lay.name].fields[i]
                        offset = m.layouts.placed[lay.name].offsets[f.name]
                        self.write(items[i], f.layout, m.move(at, space, offset), space)
            case IntConst() | FloatConst() | Sym():
                assert isinstance(lay, Leaf)
                m.store(lay.type, self.constant(init), at, 1)

    def constant(self, o: IntConst | FloatConst | Sym) -> Scalar:
        match o:
            case IntConst(t, n):
                return Ptr(0, 0) if is_ptr(t) else n
            case FloatConst(_, x):
                return x
            case Sym(name, _):
                return self.machine.symbols[name]

    # ---- running

    def run(self, name: str, args: list[Scalar]) -> list[Scalar]:
        """Calls a function from outside; `Undefined` and `Trap` come out with where they were."""
        self.stack = []
        if name not in self.functions:
            raise MirError(f"no function {name}")
        try:
            return self.enter(name, args)
        except Undefined as e:
            raise Undefined(f"{e}{self.report()}") from None
        except Trap as e:
            raise Trap(f"{e}{self.report()}") from None

    def report(self) -> str:
        """Where each call was, the innermost first."""
        p = Printer(self.module, self.table)
        out = ""
        for f in reversed(self.stack[-20:]):
            out += f"\n  in {f.fn.name} '{f.block.name}: {p.inst(f.fn, f.block.insts[f.at])}"
        return out

    def push(self, name: str, args: list[Scalar]) -> None:
        self.start(self.functions[name], args)

    def start(self, fn: Function, args: list[Scalar]) -> None:
        if len(self.stack) >= self.depth:
            raise OutOfFuel("the calls are too deep")
        values: dict[str, Scalar] = {}
        for i in range(len(args)):
            values[fn.params[i].name] = args[i]
        self.stack.append(Frame(fn, fn.blocks[0], 0, values, []))

    def read(self, f: Frame, o: Operand) -> Scalar:
        return f.values[o.name] if isinstance(o, Value) else self.constant(o)

    def enter(self, name: str, args: list[Scalar]) -> list[Scalar]:
        """Runs a call to its end. A call inside it is a frame more, not a call of Python's."""
        if name not in self.functions or not self.functions[name].blocks:
            return self.host(name, args)
        base = len(self.stack)
        self.push(name, args)
        while True:
            f = self.stack[-1]
            inst = f.block.insts[f.at]
            self.fuel -= 1
            if self.fuel < 0:
                raise OutOfFuel("the program runs too long")
            values = [self.read(f, a) for a in inst.args]
            d = self.table.defs[inst.op]
            if inst.targets:
                choose = d.choose
                assert choose is not None
                self.jump(f, inst, choose(inst, values))
                continue
            if inst.op == "ret":
                for p in f.slots:
                    self.machine.release(p)
                self.stack.pop()
                if len(self.stack) == base:
                    return values
                self.finish(self.stack[-1], values)
                continue
            if inst.op == "call_indirect":
                callee = self.machine.function_at(ptr_of(values[0]))
                have = self.functions[callee].sig()
                sig = inst.sig
                if sig is None or have.params != sig.params or have.results != sig.results:
                    raise Undefined(f"{callee} is called with another signature than its own")
                values = values[1:]
            else:
                callee = inst.callee
            if callee != "" and self.functions[callee].blocks:
                self.push(callee, values)
                continue
            if callee != "":
                self.finish(f, self.host(callee, values))
                continue
            if d.op is not None:
                body = self.linker.body(d.op, inst)
                self.start(body, values)
                continue
            meaning = d.meaning
            assert meaning is not None
            out = meaning(self.machine, inst, values)
            if inst.op == "slot":
                f.slots.append(ptr_of(out[0]))
            self.finish(f, out)

    def finish(self, f: Frame, out: list[Scalar]) -> None:
        inst = f.block.insts[f.at]
        for i in range(len(inst.results)):
            f.values[inst.results[i].name] = out[i]
        f.at += 1

    def jump(self, f: Frame, inst: Inst, which: int) -> None:
        t = inst.targets[which]
        args = [self.read(f, a) for a in t.args]  # all read before any is written
        f.block = self.blocks[f.fn.name][t.block]
        f.at = 0
        for i in range(len(args)):
            f.values[f.block.params[i].name] = args[i]

    def host(self, name: str, args: list[Scalar]) -> list[Scalar]:
        if name not in self.hosts:
            raise MirError(f"{name} is imported, and no host gives it")
        return self.hosts[name](self.machine, args)


def scalar_text(t: Type, v: Scalar) -> str:
    """A result, as the tests compare them."""
    if isinstance(v, Ptr):
        return str(v.addr)
    if isinstance(v, float):
        return "nan" if v != v else repr(v)
    return str(v)
