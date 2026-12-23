# SPDX-License-Identifier: MIT
"""One MIR function to a WebAssembly function body.

Requires `legal`, `reducible` and `plain-switch`.

Control flow is Ramsey's "Beyond Relooper" (ICFP 2022): a walk down the dominator tree. A block
that several forward edges reach (or a `switch`) is placed after a `block` whose `end` those edges
break to; a loop's header is inside a `loop`; any other block is written right where the one edge
to it is. The walk keeps a stack of its own, so a function may nest deeper than Python calls.
"""

from __future__ import annotations

from dataclasses import dataclass, field

from snkbe.bits import float_bits, log2, low_mask
from snkbe.cfg import Cfg
from snkbe.ir import FloatConst, Function, Inst, IntConst, Operand, Sig, Sym, Target, Value, type_of
from snkbe.layout import Array, Layouts, round_up
from snkbe.table import Table, layout_of, natural
from snkbe.ty import CODE, Kind, Type
from snkbe.wasm import encode as w
from snkbe.wasm.encode import put_s, put_u, value_type
from snkbe.wasm.locals import make_plan


@dataclass
class Names:
    """What the module gives the functions: indexes and addresses."""

    functions: dict[str, int]
    table: dict[str, int]  # a function's place in the table, for its address
    globals: dict[str, int]  # a global's address
    imported: dict[str, int]  # an imported global's: the wasm global that holds its address
    types: dict[str, int]  # a signature's index, by `sig_key`
    stack: int = 0  # the wasm global that is the stack pointer


def sig_key(sig: Sig) -> str:
    """The signature as WebAssembly sees it."""
    params = [str(value_type(t)) for t in sig.params]
    return ",".join(params) + ">" + ",".join([str(value_type(t)) for t in sig.results])


@dataclass
class Body:
    code: bytearray = field(default_factory=bytearray)  # with its locals' declaration
    lines: list[tuple[int, int]] = field(default_factory=list)  # offset in `code`, line


@dataclass
class Hop:
    """A step of an access chain: an index times a size, or a field's offset."""

    index: Operand | None
    size: int


# ---- the walk's steps


@dataclass
class Tree:
    """A block and all it dominates."""

    block: int


@dataclass
class Node:
    """A block's own instructions, and its edges."""

    block: int


@dataclass
class Edge:
    source: int
    target: Target


@dataclass
class Open:
    op: int
    follows: int  # the block after its `end`; -1: none
    header: int  # the loop header it starts; -1: none


@dataclass
class Close:
    pass


@dataclass
class Else:
    pass


Step = Tree | Node | Edge | Open | Close | Else


class Writer:
    def __init__(self, fn: Function, layouts: Layouts, table: Table, names: Names) -> None:
        self.fn = fn
        self.layouts = layouts
        self.table = table
        self.names = names
        self.cfg = Cfg(fn)
        self.plan = make_plan(fn, self.cfg, table)
        self.out = bytearray()
        self.lines: list[tuple[int, int]] = []
        self.opened: list[Open] = []
        # the last instruction written, if a later one may join it: where it starts, the value set
        self.set_at = -1
        self.set_name = ""
        self.repeated = False  # inside an instruction that reads its operands more than once
        self.jump_at = -1  # where a `br 0` starts that is the last instruction
        self.offsets: dict[str, int] = {}  # of the slots, in the frame
        self.frame = 0
        self.extra: list[int] = []  # the types of the locals the plan has not
        self.base = -1  # the local that holds the frame's address
        self.scratch = -1
        self.merges = self.cfg.reached_often()
        for name in self.plan.slots:
            if self.plan.uses[name] > 0:
                p = layouts.place(layout_of(self.plan.slots[name]))
                self.offsets[name] = round_up(self.frame, p.align)
                self.frame = self.offsets[name] + p.size
        self.frame = round_up(self.frame, 16)
        if self.frame:
            self.base = self.new_local(w.I32)
        for i in self.cfg.order:
            last = fn.blocks[i].insts[-1]
            if last.op == "switch":  # a jump table's labels are blocks to break out of
                for t in last.targets:
                    if not self.cfg.back_edge(i, self.cfg.index[t.block]):
                        self.merges[self.cfg.index[t.block]] = True

    def new_local(self, kind: int) -> int:
        self.extra.append(kind)
        return len(self.fn.params) + len(self.plan.types) + len(self.extra) - 1

    # ---- writing

    def op(self, code: int) -> None:
        self.set_at = -1
        self.jump_at = -1
        self.out.append(code)

    def op_u(self, code: int, n: int) -> None:
        self.op(code)
        put_u(self.out, n)

    def const(self, kind: int, n: int) -> None:
        self.op(w.I64_CONST if kind == w.I64 else w.I32_CONST)
        put_s(self.out, n)

    def get(self, v: Value) -> None:
        if self.set_at >= 0 and self.set_name == v.name:
            at = self.set_at
            if self.plan.uses[v.name] == 1 and not self.repeated:
                del self.out[at:]  # it stays on the stack
                self.set_at = -1
            else:
                self.out[at] = w.LOCAL_TEE
                self.set_at = -1
            return
        self.op_u(w.LOCAL_GET, self.plan.local[v.name])

    def set(self, v: Value) -> None:
        """Pops into the value's local, or away if nothing reads it."""
        if self.plan.uses.get(v.name, 0) == 0:
            self.op(w.DROP)
            return
        at = len(self.out)
        self.op_u(w.LOCAL_SET, self.plan.local[v.name])
        self.set_at = at
        self.set_name = v.name

    # ---- operands

    def operand(self, o: Operand) -> None:
        match o:
            case Value(name, _):
                if name in self.plan.slots:
                    self.address(o)
                elif name in self.plan.inline:
                    self.compute(self.plan.inline[name])
                else:
                    self.get(o)
            case IntConst(t, n):
                self.const(value_type(t), n)
            case FloatConst(t, x):
                self.op(w.F32_CONST if t.bits == 32 else w.F64_CONST)
                n = float_bits(x, t.bits)
                self.out.extend([(n >> (8 * i)) & 0xFF for i in range(t.bits // 8)])
            case Sym(name, t):
                if name in self.names.imported:
                    self.op_u(w.GLOBAL_GET, self.names.imported[name])
                else:
                    where = self.names.table if t.name == CODE else self.names.globals
                    self.const(w.I32, where[name])

    def offset(self, o: Operand) -> int:
        """The constant part of an address computed in place."""
        if not isinstance(o, Value):
            return 0
        if o.name in self.offsets:
            return self.offsets[o.name]
        if o.name not in self.plan.inline:
            return 0
        inst = self.plan.inline[o.name]
        if inst.op == "ptradd":
            by = inst.args[1]
            return self.offset(inst.args[0]) + (by.value if isinstance(by, IntConst) else 0)
        if inst.op != "addr":
            return 0
        total = self.offset(inst.args[0])
        for step in self.steps(inst):
            index = step.index
            if index is None:
                total += step.size
            elif isinstance(index, IntConst):
                total += index.value * step.size
        return total

    def steps(self, inst: Inst) -> list[Hop]:
        """An access chain's."""
        out: list[Hop] = []
        at = layout_of(inst)
        k = 1
        for step in inst.path:
            if step != "":
                f = self.layouts.field(at, step)
                out.append(Hop(None, self.layouts.offset(at, step)))
                at = f.layout
            else:
                assert isinstance(at, Array)
                out.append(Hop(inst.args[k], self.layouts.place(at.element).size))
                at = at.element
                k += 1
        return out

    def address_base(self, o: Operand) -> None:
        """An address without its constant part."""
        if isinstance(o, Value) and o.name in self.plan.slots:
            self.op_u(w.LOCAL_GET, self.base)
            return
        inst: Inst | None = None
        if isinstance(o, Value) and o.name in self.plan.inline:
            inst = self.plan.inline[o.name]
        if inst is None or inst.op not in ["ptradd", "addr"]:
            self.operand(o)
            return
        self.address_base(inst.args[0])
        if inst.op == "ptradd":
            if not isinstance(inst.args[1], IntConst):
                self.scaled(inst.args[1], 1)
            return
        for step in self.steps(inst):
            index = step.index
            if index is not None and not isinstance(index, IntConst):
                self.scaled(index, step.size)

    def scaled(self, index: Operand, size: int) -> None:
        """Adds an index times a size to the address on the stack."""
        self.operand(index)
        if value_type(type_of(index)) == w.I64:
            self.op(w.WRAP)
        if size != 1:
            power = size > 0 and size & (size - 1) == 0
            self.const(w.I32, log2(size) if power else size)
            self.op(w.INT_BINARY["shl" if power else "mul"])
        self.op(w.INT_BINARY["add"])

    def address(self, o: Operand) -> None:
        self.address_base(o)
        n = self.offset(o)
        if n != 0:
            self.const(w.I32, (n + (1 << 31)) % (1 << 32) - (1 << 31))
            self.op(w.INT_BINARY["add"])

    def access(self, o: Operand) -> int:
        """Writes an access's address; the offset left for the instruction itself. WebAssembly
        adds that one without wrapping, so it is only what no wrapped base could need: no
        object lies below 1024."""
        n = self.offset(o)
        if 0 <= n < 1024:
            self.address_base(o)
            return n
        self.address(o)
        return 0

    # ---- instructions

    def narrow(self, t: Type) -> None:
        """Sign-extends the i32 on the stack from an i8 or an i16."""
        if t.kind == Kind.INT and t.bits < 32:
            self.op(0xC0 if t.bits == 8 else 0xC1)

    def low(self, t: Type) -> None:
        """Zero-extends it."""
        if t.kind == Kind.INT and t.bits < 32:
            self.const(w.I32, (1 << t.bits) - 1)
            self.op(w.INT_BINARY["and"])

    def int_op(self, name: str, kind: int) -> None:
        self.op(w.INT_BINARY[name] + (w.INT_STEP if kind == w.I64 else 0))

    def binary(self, inst: Inst, t: Type) -> None:
        a, b = inst.args[0], inst.args[1]
        wide = value_type(t)
        unsigned = inst.op in ["udiv", "urem", "lshr"]
        self.operand(a)
        if unsigned:
            self.low(t)
        if inst.op in ["shl", "lshr", "ashr"] and isinstance(b, IntConst):
            self.const(wide, b.value & (t.bits - 1))
        else:
            self.operand(b)
            if inst.op in ["udiv", "urem"]:
                self.low(t)
            elif inst.op in ["shl", "lshr", "ashr"] and t.bits < 32:
                self.const(w.I32, t.bits - 1)
                self.int_op("and", w.I32)
        self.int_op(inst.op, wide)
        if inst.op not in ["and", "or", "xor", "sdiv", "srem", "ashr"]:
            self.narrow(t)

    def unary(self, inst: Inst, t: Type) -> None:
        self.operand(inst.args[0])
        small = t.bits < 32
        if small and inst.op == "ctz":
            self.const(w.I32, 1 << t.bits)
            self.int_op("or", w.I32)
        elif small:
            self.low(t)
        self.op(w.INT_UNARY[inst.op] + (0x79 - 0x67 if t.bits == 64 else 0))
        if small and inst.op == "clz":
            self.const(w.I32, 32 - t.bits)
            self.int_op("sub", w.I32)

    def overflow(self, inst: Inst, t: Type) -> None:
        """The result, then the flag from it and the operands again."""
        a, b, r, over = inst.args[0], inst.args[1], inst.results[0], inst.results[1]
        name = inst.op[0:3]
        kind = value_type(t)
        self.operand(a)
        self.operand(b)
        self.int_op(name, kind)
        self.narrow(t)
        if self.plan.uses[over.name] == 0:
            self.set(r)
            return
        # the local is needed even where only the flag is used
        self.op_u(w.LOCAL_SET, self.plan.local[r.name])
        result = self.plan.local[r.name]
        if inst.op == "sub.ovfu":
            self.operand(a)
            self.operand(b)
            self.op(w.ICMP["ult"] + (w.ICMP_STEP if kind == w.I64 else 0))
        elif inst.op == "add.ovfu":
            self.op_u(w.LOCAL_GET, result)
            self.operand(a)
            self.op(w.ICMP["ult"] + (w.ICMP_STEP if kind == w.I64 else 0))
        elif name == "mul":
            self.product(inst, t, result)
        else:
            for k in [0, 1]:
                self.operand(a if k == 0 or name == "sub" else b)
                if k == 0 and name == "sub":
                    self.operand(b)
                else:
                    self.op_u(w.LOCAL_GET, result)
                self.int_op("xor", kind)
            self.int_op("and", kind)
            self.const(kind, 0)
            self.op(w.I64_LT_S if kind == w.I64 else w.I32_LT_S)
        self.set(over)

    def product(self, inst: Inst, t: Type, result: int) -> None:
        """Whether a product up to 32 bits wide is another at 64."""
        signed = inst.op == "mul.ovf"
        for o in inst.args:
            self.operand(o)
            self.widen(t, signed)
        self.int_op("mul", w.I64)
        self.op_u(w.LOCAL_GET, result)
        self.widen(t, signed)
        self.op(w.I64_NE)

    def widen(self, t: Type, signed: bool) -> None:
        if not signed:
            self.low(t)
        self.op(w.EXTEND_S if signed else w.EXTEND_U)

    def compare(self, inst: Inst, t: Type) -> None:
        a, b = inst.args[0], inst.args[1]
        if t.kind == Kind.FLOAT:
            step = w.FCMP_STEP if t.bits == 64 else 0
            self.operand(a)
            self.operand(b)
            self.op(w.FCMP[inst.pred] + step)
            return
        wide = value_type(t) == w.I64
        self.operand(a)
        if inst.pred == "eq" and isinstance(b, IntConst) and b.value == 0:
            self.op(w.I64_EQZ if wide else w.I32_EQZ)
            return
        self.operand(b)
        self.op(w.ICMP[inst.pred] + (w.ICMP_STEP if wide else 0))

    def convert(self, inst: Inst, t: Type) -> None:
        source = type_of(inst.args[0])
        big = value_type(t) == w.I64
        self.operand(inst.args[0])
        match inst.op:
            case "sext":
                if big:
                    self.op(w.EXTEND_S)
            case "zext":
                self.low(source)
                if big:
                    self.op(w.EXTEND_U)
                else:
                    self.narrow(t)
            case "trunc":
                if source.bits == 64:
                    self.op(w.WRAP)
                self.narrow(t)
            case "fext":
                self.op(0xBB)
            case "fround":
                self.op(0xB6)
            case "stof" | "utof":
                if inst.op == "utof":
                    self.low(source)
                first = 0xB2 if t.bits == 32 else 0xB7
                first += 2 if source.bits == 64 else 0
                self.op(first + (1 if inst.op == "utof" else 0))
            case "ftos" | "ftou":
                self.op(w.PREFIX)
                put_u(
                    self.out,
                    (4 if big else 0)
                    + (2 if source.bits == 64 else 0)
                    + (1 if inst.op == "ftou" else 0),
                )
                if t.bits < 32:
                    self.clamp(t, inst.op == "ftos")
            case "bitsf":
                self.op(0xBD if big else 0xBC)
            case "fbits":
                self.op(0xBF if t.bits == 64 else 0xBE)
            case _:
                pass  # ptoi, itop: a pointer is an i32

    def clamp(self, t: Type, signed: bool) -> None:
        """The i32 on the stack to an i8's or an i16's range."""
        if self.scratch < 0:
            self.scratch = self.new_local(w.I32)
        if signed:
            limits = [("slt", low_mask(t.bits)), ("sgt", -low_mask(t.bits) - 1)]
        else:
            limits = [("ult", (1 << t.bits) - 1)]
        for pred, limit in limits:
            self.op_u(w.LOCAL_TEE, self.scratch)
            self.const(w.I32, limit)
            self.op_u(w.LOCAL_GET, self.scratch)
            self.const(w.I32, limit)
            self.op(w.ICMP[pred])
            self.op(w.SELECT)
        if not signed:
            self.narrow(t)

    def memarg(self, inst: Inst, code: int, offset: int) -> None:
        assert inst.type is not None
        most = self.layouts.data.size(inst.type)  # what WebAssembly lets a hint say
        self.op_u(code, log2(min(natural(self.layouts, inst), most)))
        put_u(self.out, offset)

    def size(self, o: Operand) -> None:
        """A count of bytes, unsigned, as the i32 the memory instructions take."""
        self.operand(o)
        if value_type(type_of(o)) == w.I64:
            self.op(w.WRAP)
        self.low(type_of(o))

    def compute(self, inst: Inst) -> None:
        """Leaves the instruction's one result on the stack."""
        t = inst.type
        assert t is not None
        name = inst.op
        if name in w.INT_BINARY:
            self.binary(inst, t)
        elif name in w.INT_UNARY:
            self.unary(inst, t)
        elif name in w.FLOAT:
            for a in inst.args:
                self.operand(a)
            self.op(w.FLOAT[name] + (w.FLOAT_STEP if t.bits == 64 else 0))
        elif name in ["icmp", "fcmp"]:
            self.compare(inst, t)
        elif name == "select":
            self.operand(inst.args[1])
            self.operand(inst.args[2])
            self.operand(inst.args[0])
            self.op(w.SELECT)
        elif name == "load":
            offset = self.access(inst.args[0])
            self.memarg(inst, w.LOADS[(t.kind, t.bits)], offset)
        elif name in ["addr", "ptradd"]:
            whole = Value(inst.results[0].name, t)
            if whole.name not in self.plan.inline:
                # its parts are read as if it were computed in place
                self.plan.inline[whole.name] = inst
                self.address(whole)
                del self.plan.inline[whole.name]
            else:
                self.address(whole)
        else:
            self.convert(inst, t)

    def inst(self, inst: Inst) -> None:
        """An instruction that is not a block's last."""
        if self.plan.skipped(inst):
            return
        if inst.line:
            self.lines.append((len(self.out), inst.line))
        match inst.op:
            case "store":
                assert inst.type is not None
                offset = self.access(inst.args[1])
                self.operand(inst.args[0])
                self.memarg(inst, w.STORES[(inst.type.kind, inst.type.bits)], offset)
            case "memcpy" | "memmove" | "memset":
                self.operand(inst.args[0])
                self.operand(inst.args[1])
                self.size(inst.args[2])
                self.op(w.PREFIX)
                self.out.extend(b"\x0b\x00" if inst.op == "memset" else b"\x0a\x00\x00")
            case "call" | "call_indirect":
                rest = inst.args if inst.sig is None else inst.args[1:]
                for a in rest:
                    self.operand(a)
                if inst.sig is None:
                    self.op_u(w.CALL, self.names.functions[inst.callee])
                else:
                    self.operand(inst.args[0])
                    self.op_u(w.CALL_INDIRECT, self.names.types[sig_key(inst.sig)])
                    put_u(self.out, 0)
                for r in reversed(inst.results):
                    self.set(r)
            case "add.ovf" | "sub.ovf" | "mul.ovf" | "add.ovfu" | "sub.ovfu" | "mul.ovfu":
                assert inst.type is not None
                self.repeated = True
                self.overflow(inst, inst.type)
                self.repeated = False
            case _:
                self.compute(inst)
                self.set(inst.results[0])

    # ---- control

    def label(self, source: int, to: int) -> int:
        """How many blocks out a branch goes."""
        back = self.cfg.back_edge(source, to)
        for k in range(len(self.opened)):
            o = self.opened[-1 - k]
            if (o.header if back else o.follows) == to:
                return k
        raise AssertionError(f"no block open for @{self.fn.blocks[to].name}")

    def jumps(self, source: int, t: Target) -> bool:
        """Whether an edge is a branch, not the target written in place."""
        to = self.cfg.index[t.block]
        return self.merges[to] or self.cfg.back_edge(source, to)

    def edge(self, e: Edge) -> list[Step]:
        to = self.cfg.index[e.target.block]
        params = self.fn.blocks[to].params
        moved: list[Value] = []
        for i in range(len(params)):
            a = e.target.args[i]
            if self.plan.uses.get(params[i].name, 0) == 0:
                continue
            reads = isinstance(a, Value) and a.name in self.plan.local
            if reads and isinstance(a, Value):
                if self.plan.local[a.name] == self.plan.local[params[i].name]:
                    continue
            self.operand(a)
            moved.append(params[i])
        for p in reversed(moved):
            self.op_u(w.LOCAL_SET, self.plan.local[p.name])
        if not self.jumps(e.source, e.target):
            return [Tree(to)]
        at = len(self.out)
        k = self.label(e.source, to)
        self.op_u(w.BR, k)
        self.jump_at = at if k == 0 else -1
        return []

    def node(self, i: int) -> list[Step]:
        b = self.fn.blocks[i]
        for inst in b.insts[:-1]:
            self.inst(inst)
        last = b.insts[-1]
        if last.line:
            self.lines.append((len(self.out), last.line))
        match last.op:
            case "br":
                return [Edge(i, last.targets[0])]
            case "brif":
                yes, no = last.targets[0], last.targets[1]
                self.operand(last.args[0])
                if not yes.args and self.jumps(i, yes):
                    self.op_u(w.BR_IF, self.label(i, self.cfg.index[yes.block]))
                    return [Edge(i, no)]
                if not no.args and self.jumps(i, no):
                    self.op(w.I32_EQZ)
                    self.op_u(w.BR_IF, self.label(i, self.cfg.index[no.block]))
                    return [Edge(i, yes)]
                return [Open(w.IF, -1, -1), Edge(i, yes), Else(), Edge(i, no), Close()]
            case "switch":
                self.switch(i, last)
            case "ret":
                for a in last.args:
                    self.operand(a)
                if self.frame:
                    self.op_u(w.LOCAL_GET, self.base)
                    self.const(w.I32, self.frame)
                    self.int_op("add", w.I32)
                    self.op_u(w.GLOBAL_SET, self.names.stack)
                self.op(w.RETURN)
            case _:
                self.op(w.UNREACHABLE)
        return []

    def switch(self, i: int, last: Inst) -> None:
        """A jump table where the cases are close together, else a comparison each."""
        labels = [self.label(i, self.cfg.index[t.block]) for t in last.targets]
        assert last.type is not None
        kind = value_type(last.type)
        if not last.cases:
            self.op_u(w.BR, labels[0])
            return
        low, high = min(last.cases), max(last.cases)
        self.operand(last.args[0])
        if high - low < 4 * len(last.cases) + 8 and kind == w.I32:
            if low != 0:
                self.const(w.I32, low)
                self.int_op("sub", w.I32)
            self.op_u(w.BR_TABLE, high - low + 1)
            by_case: dict[int, int] = {}
            for k in range(len(last.cases)):
                by_case[last.cases[k]] = labels[k]
            for n in range(low, high + 1):
                put_u(self.out, by_case.get(n, labels[-1]))
            put_u(self.out, labels[-1])
            return
        held = self.new_local(kind)
        self.op_u(w.LOCAL_SET, held)
        for k in range(len(last.cases)):
            self.op_u(w.LOCAL_GET, held)
            self.const(kind, last.cases[k])
            self.op(w.ICMP["eq"] + (w.ICMP_STEP if kind == w.I64 else 0))
            self.op_u(w.BR_IF, labels[k])
        self.op_u(w.BR, labels[-1])

    def tree(self, i: int) -> list[Step]:
        """A block inside the `loop` it heads and the `block`s its merge children follow."""
        after = [c for c in self.cfg.children[i] if self.merges[c]]
        after.sort(key=lambda c: self.cfg.rank[c])
        steps: list[Step] = []
        if self.cfg.loop_header(i):
            steps.append(Open(w.LOOP, -1, i))
        for c in reversed(after):
            steps.append(Open(w.BLOCK, c, -1))
        steps.append(Node(i))
        for c in after:
            steps.append(Close())
            steps.append(Tree(c))
        if self.cfg.loop_header(i):
            steps.append(Close())
        return steps

    def write(self) -> Body:
        if self.frame:
            self.op_u(w.GLOBAL_GET, self.names.stack)
            self.const(w.I32, self.frame)
            self.int_op("sub", w.I32)
            self.op_u(w.LOCAL_TEE, self.base)
            self.op_u(w.GLOBAL_SET, self.names.stack)
        work: list[Step] = [Tree(0)]
        while work:
            step = work.pop()
            more: list[Step] = []
            match step:
                case Tree(i):
                    more = self.tree(i)
                case Node(i):
                    more = self.node(i)
                case Edge():
                    more = self.edge(step)
                case Open(code, _, _):
                    self.opened.append(step)
                    self.op_u(code, w.VOID)
                case Else():
                    self.op(w.ELSE)
                case Close():
                    if self.jump_at >= 0 and self.opened[-1].header < 0:
                        del self.out[self.jump_at :]  # to where the `end` falls through to
                    self.opened.pop()
                    self.op(w.END)
            more.reverse()
            work.extend(more)
        if self.fn.results:
            self.op(w.UNREACHABLE)  # every path has left; the validator does not know
        self.op(w.END)
        return self.finish()

    def finish(self) -> Body:
        kinds = self.plan.types + self.extra
        runs: list[tuple[int, int]] = []
        for kind in kinds:
            if runs and runs[-1][1] == kind:
                runs[-1] = (runs[-1][0] + 1, kind)
            else:
                runs.append((1, kind))
        body = Body()
        put_u(body.code, len(runs))
        for count, kind in runs:
            put_u(body.code, count)
            body.code.append(kind)
        body.lines = [(at + len(body.code), line) for at, line in self.lines]
        body.code.extend(self.out)
        return body


def native(inst: Inst) -> bool:
    """The instructions this writer knows."""
    if inst.op in ["mul.ovf", "mul.ovfu"]:
        return inst.type is not None and inst.type.bits < 64
    known = [
        "icmp", "fcmp", "select", "load", "store", "slot", "addr", "ptradd", "memcpy", "memmove",
        "memset", "call", "call_indirect", "br", "brif", "switch", "ret", "trap", "unreachable",
        "sext", "zext", "trunc", "fext", "fround", "stof", "utof", "ftos", "ftou", "bitsf",
        "fbits", "ptoi", "itop", "add.ovf", "sub.ovf", "add.ovfu", "sub.ovfu",
    ]  # fmt: skip
    return inst.op in w.INT_BINARY or inst.op in w.INT_UNARY or inst.op in w.FLOAT or inst.op in known

