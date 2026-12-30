# SPDX-License-Identifier: MIT
"""Functions of core MIR to machine code, each value being where `alloc.py` put it.

Requires `core-types`. The System V convention: ints and floats in registers, up to two results. A comparison or an
overflow test that only the branch behind it reads becomes one with it; what an immediate or a memory operand can say needs no
register. An instruction it does not know is refused (`Refused`), not called for.
"""

from __future__ import annotations

from snkbe.bits import float_bits
from snkbe.ir import (
    FloatConst,
    Function,
    Inst,
    IntConst,
    Module,
    Operand,
    Sym,
    Target,
    Value,
    type_of,
)
from snkbe.layout import Array, Layouts, Named
from snkbe.table import layout_of
from snkbe.ty import Type, is_float
from snkx64.alloc import CALLEE_SAVED, Allocation, Refused
from snkx64.asm import *

INT_ARGS = [RDI, RSI, RDX, RCX, R8, R9]
X1, X2 = 14, 15  # the emitter's own floats
ALU = {"add": ADD, "sub": SUB, "and": AND, "or": OR, "xor": XOR}
SHIFTS = {"shl": SHL, "lshr": SHR, "ashr": SAR}
SSE = {"fadd": ADDSD, "fsub": SUBSD, "fmul": MULSD, "fdiv": DIVSD}
CONDITIONS = {
    "eq": E,
    "ne": NE,
    "slt": L,
    "sle": LE,
    "sgt": G,
    "sge": GE,
    "ult": B,
    "ule": BE,
    "ugt": A,
    "uge": AE,
}
TURNED = {E: E, NE: NE, L: G, LE: GE, G: L, GE: LE, B: A, BE: AE, A: B, AE: BE}
SIGN = 1 << 63

Source = Place | FloatConst | IntConst  # where a move takes it from
Move = tuple[Place, Source, bool]  # to, from, whether it is a float


def convention(types: list[Type]) -> list[int]:
    """Where arguments of these types go: a register's number, or -1, -2 for the first and second on the stack."""
    out: list[int] = []
    ints = floats = stack = 0
    for t in types:
        if is_float(t) and floats < 8:
            out.append(floats)
            floats += 1
        elif not is_float(t) and ints < 6:
            out.append(INT_ARGS[ints])
            ints += 1
        else:
            stack += 1
            out.append(-stack)
    return out


def unsigned(args: list[Operand]) -> None:
    """A register holds an i8 with zeros above, so a constant is one too."""
    for i in range(len(args)):
        a = args[i]
        if isinstance(a, IntConst) and a.type.bits == 8:
            args[i] = IntConst(a.type, a.value & 255)


class Emitter:
    def __init__(
        self,
        asm: Asm,
        fn: Function,
        layouts: Layouts,
        known: dict[str, bool],
        registers: int = 99,
    ) -> None:
        self.asm = asm
        self.fn = fn
        self.layouts = layouts
        self.known = known  # the functions of the module that have code
        self.a = Allocation(fn, registers)
        saved = [r for r in CALLEE_SAVED if r in self.a.used]
        self.saved = saved
        self.masked: Inst | None = None
        self.next = ""
        # (at the bottom, the arguments of calls that no register is left for)
        self.out = 0
        for b in fn.blocks:
            for inst in b.insts:
                if inst.op == "call":
                    self.out = max(
                        self.out,
                        8
                        * len(
                            [
                                p
                                for p in convention([type_of(a) for a in inst.args])
                                if p < 0
                            ]
                        ),
                    )
        self.frame = self.out + 8 * self.a.slots
        # (the stack is a multiple of 16 where a call is made)
        if (self.frame + 8 * len(saved) + 8) % 16:
            self.frame += 8

    # ---- places

    def place(self, v: Value) -> Place:
        i = self.a.intervals[v.name]
        return i.place if i.place >= 0 else Mem(RSP, self.out + 8 * i.slot)

    def int_place(self, o: Operand, scratch: int) -> Place:
        """A register or memory that has it; a constant is put in `scratch`."""
        if isinstance(o, Value):
            return self.place(o)
        if isinstance(o, IntConst):
            self.asm.set(scratch, o.value)
            return scratch
        if isinstance(o, Sym):
            self.asm.symbol(scratch, o.name)
            return scratch
        raise Refused("a float where an int is wanted")

    def int_register(self, o: Operand, scratch: int) -> int:
        p = self.int_place(o, scratch)
        if isinstance(p, int):
            return p
        self.asm.mov(scratch, p)
        return scratch

    def float_place(self, o: Operand) -> Place:
        if isinstance(o, FloatConst):
            return Pool(float_bits(o.value, 64))
        assert isinstance(o, Value)
        return self.place(o)

    def immediate(self, o: Operand) -> bool:
        return isinstance(o, IntConst) and -(1 << 31) <= o.value < 1 << 31

    def move(self, to: Place, source: Source, floats: bool) -> None:
        asm = self.asm
        if isinstance(source, IntConst):
            if isinstance(to, int):
                asm.set(to, source.value)
            elif self.immediate(source) and isinstance(to, Mem):
                asm.op(0, True, [0xC7], 0, to, 4)
                asm.number(source.value, 4)
            else:
                asm.set(RAX, source.value)
                self.move(to, RAX, False)
            return
        if isinstance(source, FloatConst):
            self.move(to, Pool(float_bits(source.value, 64)), floats)
            return
        if to == source:
            return
        if floats:
            if isinstance(to, int):
                asm.movsd(to, source)
            else:
                assert isinstance(to, Mem)
                x = source if isinstance(source, int) else X1
                asm.movsd(x, source)
                asm.store_sd(to, x)
        elif isinstance(to, int):
            asm.mov(to, source)
        else:
            assert isinstance(to, Mem)
            r = source if isinstance(source, int) else RAX
            asm.mov(r, source)
            asm.store(to, r)

    def moves(self, some: list[Move]) -> None:
        """All at once: none is written before it was read."""
        todo = [m for m in some if m[0] != m[1]]
        while todo:
            ready = -1
            for i in range(len(todo)):
                m = todo[i]
                if not any(
                    [m[0] == o[1] and m[2] == o[2] for o in todo]
                ):  # (none reads its own place)
                    ready = i
                    break
            if ready >= 0:
                m = todo.pop(ready)
                self.move(m[0], m[1], m[2])
                continue
            # a ring: one of its sources is kept aside
            _, source, floats = todo[0]
            aside = X2 if floats else R11
            self.move(aside, source, floats)
            todo = [
                (m[0], aside if m[1] == source and m[2] == floats else m[1], m[2])
                for m in todo
            ]

    def source(self, o: Operand) -> Source:
        if isinstance(o, Value):
            return self.place(o)
        if isinstance(o, Sym):
            raise Refused("an address as an argument")
        return o

    def edge(self, t: Target) -> list[Move]:
        params = self.fn.blocks[self.a.cfg.index[t.block]].params
        return [
            (self.place(params[i]), self.source(t.args[i]), is_float(params[i].type))
            for i in range(len(params))
        ]

    # ---- a function

    def run(self) -> None:
        asm = self.asm
        fn = self.fn
        for b in fn.blocks:
            for inst in b.insts:
                unsigned(inst.args)
                for t in inst.targets:
                    unsigned(t.args)
        asm.label(f"${fn.name}")
        for r in self.saved:
            asm.push(r)
        if self.frame:
            asm.alu_imm(SUB, RSP, self.frame)
        moves: list[Move] = []
        where = convention([p.type for p in fn.params])
        above = self.frame + 8 * len(self.saved) + 8
        for i in range(len(where)):
            p = fn.params[i]
            moves.append(
                (
                    self.place(p),
                    where[i] if where[i] >= 0 else Mem(RSP, above - 8 * (where[i] + 1)),
                    is_float(p.type),
                )
            )
        self.moves(moves)
        order = [b for b in self.a.order if b not in self.a.cold] + [
            b for b in self.a.order if b in self.a.cold
        ]
        for i in range(len(order)):
            asm.label(self.name(fn.blocks[order[i]].name))
            self.next = fn.blocks[order[i + 1]].name if i + 1 < len(order) else ""
            self.block(fn.blocks[order[i]].insts)

    def name(self, block: str) -> str:
        return f"{self.fn.name}'{block}"

    def block(self, insts: list[Inst]) -> None:
        last = insts[-1]
        fused = len(insts) > 1 and last.op == "brif" and self.fuses(insts[-2], last)
        count = len(insts) - (2 if fused else 1)
        self.masked = None
        if fused and count and self.is_mask(insts[count - 1], insts[-2]):
            count -= 1
            self.masked = insts[count]
        k = 0
        while k < count:
            self.inst(insts[k])
            k += 1
        self.end(last, insts[-2] if fused else None)

    def fuses(self, inst: Inst, last: Inst) -> bool:
        on = last.args[0]
        if (
            not isinstance(on, Value)
            or inst.results == []
            or inst.results[-1].name != on.name
            or self.a.uses[on.name] != 1
        ):
            return False
        return inst.op in ["icmp", "fcmp"] or inst.op in [
            "add_ovf",
            "sub_ovf",
            "mul_ovf",
        ]

    def is_mask(self, inst: Inst, test: Inst) -> bool:
        """`and(x, 8)`, of which only `eq(.., 0)` is asked: one instruction for both."""
        if (
            inst.op != "and"
            or test.op != "icmp"
            or test.pred not in ["eq", "ne"]
            or not self.immediate(inst.args[1])
        ):
            return False
        x, zero = test.args
        name = inst.results[0].name
        return (
            isinstance(x, Value)
            and x.name == name
            and isinstance(zero, IntConst)
            and zero.value == 0
            and self.a.uses[name] == 1
        )

    def leave(self) -> None:
        if self.frame:
            self.asm.alu_imm(ADD, RSP, self.frame)
        for r in reversed(self.saved):
            self.asm.pop(r)
        self.asm.raw(0xC3)

    def results(self, types: list[Type]) -> list[int]:
        """The registers that a function's results are in."""
        out: list[int] = []
        ints = floats = 0
        for t in types:
            if is_float(t):
                out.append(floats)
                floats += 1
            else:
                out.append(RAX if ints == 0 else RDX)
                ints += 1
        if len(types) > 2:
            raise Refused("many results")
        return out

    def end(self, last: Inst, test: Inst | None) -> None:
        asm = self.asm
        if last.op == "br":
            self.moves(self.edge(last.targets[0]))
            self.go(last.targets[0].block)
        elif last.op == "ret":
            to = self.results(self.fn.results)
            self.moves(
                [
                    (to[i], self.source(last.args[i]), is_float(self.fn.results[i]))
                    for i in range(len(to))
                ]
            )
            self.leave()
        elif last.op == "brif":
            conds = [NE] if test is None else self.test(test)
            if test is None:
                r = self.int_register(last.args[0], RAX)
                asm.test(r, r)
            yes, no = last.targets
            yes_moves, no_moves = self.edge(yes), self.edge(no)
            if len(conds) == 1:
                if not [m for m in no_moves if m[0] != m[1]] and yes.block == self.next:
                    asm.jump_if(conds[0] ^ 1, self.name(no.block))
                    self.moves(yes_moves)
                    return
                if not [m for m in yes_moves if m[0] != m[1]]:
                    asm.jump_if(conds[0], self.name(yes.block))
                    self.moves(no_moves)
                    self.go(no.block)
                    return
            # (two for floats: `==` is E and not P, `!=` is NE or P)
            other = f"{self.name(yes.block)}'{len(asm.code)}"
            if conds == [E, NP]:
                asm.jump_if(NE, other)
                asm.jump_if(P, other)
                first, second = (yes, yes_moves), (no, no_moves)
            else:
                for cond in conds:
                    asm.jump_if(cond, other)
                first, second = (no, no_moves), (yes, yes_moves)
            self.moves(first[1])
            asm.jump(self.name(first[0].block))
            asm.label(other)
            self.moves(second[1])
            self.go(second[0].block)
        elif last.op in ["trap", "unreachable"]:
            asm.raw(0x0F, 0x0B)
        else:
            raise Refused(f"the branch {last.op}")

    def go(self, block: str) -> None:
        if block != self.next:
            self.asm.jump(self.name(block))

    # ---- tests

    def test(self, inst: Inst) -> list[int]:
        """Leaves the flags, and says which conditions hold: all of [E, NP], any of others."""
        asm = self.asm
        if inst.op == "icmp":
            a, b = inst.args
            cond = CONDITIONS[inst.pred]
            if self.masked is not None:
                x, mask = self.masked.args
                assert isinstance(mask, IntConst)
                self.asm.test_imm(self.int_place(x, RAX), mask.value)
                return [cond]
            if type_of(a).bits == 8 and inst.pred[0] == "s":
                raise Refused("an order of i8")
            if not isinstance(a, Value) or self.immediate(a):
                a, b, cond = b, a, TURNED[cond]
            if self.immediate(b) and isinstance(b, IntConst):
                p = self.int_place(a, RAX)
                if b.value == 0 and isinstance(p, int) and cond in [E, NE, L, GE]:
                    asm.test(p, p)
                    return [{L: S, GE: NS}.get(cond, cond)]
                asm.alu_imm(CMP, p, b.value)
                return [cond]
            r = self.int_register(a, RAX)
            asm.alu(CMP, r, self.int_place(b, R11))
            return [cond]
        if inst.op == "fcmp":
            x, y = inst.args
            if inst.pred in ["lt", "le"]:  # (with a NaN neither A nor AE holds)
                x, y = y, x
            p1 = self.float_place(x)
            r1 = p1 if isinstance(p1, int) else X1
            asm.movsd(r1, p1)
            asm.compare_sd(r1, self.float_place(y))
            return {"eq": [E, NP], "ne": [NE, P]}.get(
                inst.pred, [A if inst.pred in ["lt", "gt"] else AE]
            )
        self.binary(inst)
        return [O]

    def flag(self, inst: Inst, to: Place) -> None:
        """The same as a value, 1 or 0."""
        asm = self.asm
        conds = self.test(inst)
        asm.setcc(conds[0], RAX)
        if len(conds) == 2:
            asm.setcc(conds[1], RDX)
            asm.alu(AND if conds[0] == E else OR, RAX, RDX)
        self.move(to, RAX, False)

    # ---- instructions

    def binary(self, inst: Inst) -> None:
        """An int operation; the flags are left as it sets them."""
        asm = self.asm
        op = inst.op.removesuffix("_ovf")
        a, b = inst.args
        to = self.place(inst.results[0])
        if op != "sub" and isinstance(a, IntConst):
            a, b = b, a
        if op != "sub" and isinstance(b, Value) and self.place(b) == to:
            a, b = b, a
        if op == "mul" and self.immediate(b) and isinstance(b, IntConst):
            w = to if isinstance(to, int) else RAX
            asm.imul_imm(w, self.int_place(a, RAX), b.value)
            self.move(to, w, False)
            return
        if op == "and" and isinstance(b, IntConst) and b.value == (1 << 32) - 1:
            w = to if isinstance(to, int) else RAX
            asm.mov32(w, self.int_place(a, RAX))
            self.move(to, w, False)
            return
        imm = self.immediate(b)
        right: Place = 0 if imm else self.int_place(b, R11)
        w = to if isinstance(to, int) and (imm or right != to) else RAX
        self.move(w, self.source(a), False)
        if op == "mul":
            asm.imul(w, right)
        elif imm and isinstance(b, IntConst):
            asm.alu_imm(ALU[op], w, b.value)
        else:
            asm.alu(ALU[op], w, right)
        self.move(to, w, False)

    def inst(self, inst: Inst) -> None:
        asm = self.asm
        op = inst.op
        for t in [r.type for r in inst.results] + [
            type_of(a) for a in inst.args if op != "call" or isinstance(a, Value)
        ]:
            if t.bits not in [0, 8, 64] or t.lanes != 1:
                raise Refused(f"{op} of {t.bits} bits")
        if (
            inst.type is not None
            and inst.type.bits == 8
            and op in ["add", "sub", "mul", "shl", "add_ovf", "sub_ovf", "mul_ovf"]
        ):
            raise Refused(f"{op} of 8 bits")
        if op == "call":
            self.call(inst)
            return
        if op == "store":
            self.store(inst)
            return
        if not inst.results:
            raise Refused(op)
        to = self.place(inst.results[0])
        floats = is_float(inst.results[0].type)
        w = (
            to if isinstance(to, int) else X1 if floats else RAX
        )  # where it is worked out
        a = inst.args
        if op in ALU or op == "mul":
            self.binary(inst)
            return
        if op in ["add_ovf", "sub_ovf", "mul_ovf"]:
            self.binary(inst)
            if not self.a.uses.get(inst.results[1].name, 0):
                return
            asm.setcc(O, RAX)
            self.move(self.place(inst.results[1]), RAX, False)
            return
        if op in ["icmp", "fcmp"]:
            self.flag(inst, to)
            return
        if op in SHIFTS:
            by = a[1]
            if not isinstance(by, IntConst):
                raise Refused("a shift by what is not known")
            self.move(w, self.source(a[0]), False)
            asm.shift(SHIFTS[op], w, by.value & 63)
        elif op in ["sdiv", "srem"]:
            self.move(RAX, self.source(a[0]), False)
            asm.idiv(self.int_place(a[1], R11))
            w = RAX if op == "sdiv" else RDX
        elif op == "select":
            if floats:
                raise Refused("a select of floats")
            c = self.int_register(a[0], R11)
            asm.mov(RDX, c)
            self.move(RAX, self.source(a[2]), False)
            other = self.int_place(a[1], R11)
            asm.test(RDX, RDX)
            asm.cmov(NE, RAX, other)
            w = RAX
        elif op in ["zext", "trunc"]:
            asm.low_byte(w, self.int_place(a[0], RAX))
        elif op in SSE:
            left, right = a
            if op in ["fadd", "fmul"] and (
                isinstance(left, FloatConst) or self.float_place(right) == to
            ):
                left, right = right, left
            p = self.float_place(right)
            if p == w:
                w = X1
            asm.movsd(w, self.float_place(left))
            asm.sse(SSE[op], w, p)
        elif op == "fsqrt":
            asm.sse(SQRTSD, w, self.float_place(a[0]))
        elif op in ["fneg", "fabs"]:
            asm.movsd(X2, Pool(SIGN if op == "fneg" else SIGN - 1))
            p = self.float_place(a[0])
            asm.movsd(w, p)
            asm.logic_sd(0x57 if op == "fneg" else 0x54, w, X2)
        elif op == "stof":
            asm.to_float(w, self.int_place(a[0], RAX))
        elif op == "bitsf":
            p = self.float_place(a[0])
            if isinstance(p, int):
                asm.float_bits(w, p)
            elif isinstance(p, Mem):
                asm.mov(w, p)
            else:
                assert isinstance(p, Pool)
                asm.set(w, p.bits)
        elif op == "fbits":
            q = self.int_place(a[0], RAX)
            if isinstance(q, int):
                asm.bits_float(w, q)
            else:
                asm.movsd(w, q)
        elif op in ["itop", "ptoi"]:
            self.move(w, self.source(a[0]), False)
        elif op == "load":
            m = Mem(self.int_register(a[0], RAX), 0)
            if floats:
                asm.movsd(w, m)
            elif inst.type is not None and inst.type.bits == 8:
                asm.low_byte(w, m)
            else:
                asm.mov(w, m)
        elif op == "ptradd":
            self.binary(Inst("add", inst.type, a, inst.results))
            return
        elif op == "addr":
            self.address(inst, w)
        else:
            raise Refused(f"the instruction {op}")
        self.move(to, w, floats)

    def store(self, inst: Inst) -> None:
        asm = self.asm
        x, p = inst.args
        m = Mem(self.int_register(p, R11), 0)
        if is_float(type_of(x)):
            q = self.float_place(x)
            r = q if isinstance(q, int) else X1
            asm.movsd(r, q)
            asm.store_sd(m, r)
        elif type_of(x).bits == 8:
            asm.store8(m, self.int_register(x, RAX))
        else:
            asm.store(m, self.int_register(x, RAX))

    def address(self, inst: Inst, w: int) -> None:
        """A path of fields and indexes: what is constant is summed, each index is scaled and added."""
        asm = self.asm
        at = layout_of(inst)
        offset = 0
        k = 1
        base = self.int_register(inst.args[0], RAX)
        for step in inst.path:
            if step:
                assert isinstance(at, Named)
                offset += self.layouts.placed[at.name].offsets[step]
                at = self.layouts.field(at, step).layout
                continue
            assert isinstance(at, Array)
            at = at.element
            size = self.layouts.place(at).size
            i = inst.args[k]
            k += 1
            if isinstance(i, IntConst):
                offset += i.value * size
                continue
            if type_of(i).bits != 64:
                raise Refused("an index of fewer bits")
            r = self.int_register(i, R11)
            if size in [1, 2, 4, 8]:
                asm.lea_scaled(RAX, base, r, [1, 2, 4, 8].index(size), 0)
            else:
                asm.imul_imm(RDX, r, size)
                asm.lea_scaled(RAX, base, RDX, 0, 0)
            base = RAX
        if offset:
            asm.lea(w, Mem(base, offset))
        else:
            asm.mov(w, base)

    def call(self, inst: Inst) -> None:
        asm = self.asm
        moves: list[Move] = []
        where = convention([type_of(a) for a in inst.args])
        for i in range(len(where)):
            a = inst.args[i]
            moves.append(
                (
                    where[i] if where[i] >= 0 else Mem(RSP, -8 * (where[i] + 1)),
                    self.source(a),
                    is_float(type_of(a)),
                )
            )
        self.moves(moves)
        if inst.callee in self.known:
            asm.call(f"${inst.callee}")
        else:
            asm.symbol(RAX, inst.callee)
            asm.call_register(RAX)
        types = [r.type for r in inst.results]
        got = self.results(types)
        self.moves(
            [
                (self.place(inst.results[i]), got[i], is_float(types[i]))
                for i in range(len(types))
            ]
        )


def compile_module(
    module: Module, registers: int = 99
) -> tuple[bytes, dict[str, int], list[tuple[int, str]]]:
    """The code of the module's functions, one after another; where each begins; and where the address of a function
    outside is to be written."""
    asm = Asm()
    layouts = module.layouts()
    known = {f.name: True for f in module.functions if f.blocks}
    starts: dict[str, int] = {}
    for f in module.functions:
        if f.blocks:
            while len(asm.code) % 16:
                asm.raw(0xCC)
            starts[f.name] = len(asm.code)
            Emitter(asm, f, layouts, known, registers).run()
    return asm.finish(), starts, asm.symbols
