# SPDX-License-Identifier: MIT
"""Random MIR programs that are defined: whatever they compute, nothing in them is undefined.

Each program is made of a seed alone. It has structs, globals, a table of functions and functions
whose flow graph is any at all (loops entered at several places, branches of every
kind); it ends because each function's entry and each block a backward edge goes to counts `fuel`
down. Divisors, indexes and offsets are masked into range, and a NaN is made the one NaN
before its bits can be seen, since MIR leaves them open.
"""

from __future__ import annotations

import math
import random

from snkbe.cfg import Cfg, drop_unreached
from snkbe.ir import (
    Block,
    FloatConst,
    Function,
    Global,
    Group,
    Init,
    Inst,
    IntConst,
    Module,
    Operand,
    Sig,
    Sym,
    Target,
    Text,
    Value,
    Zero,
    fn_sym,
)
from snkbe.layout import Array, DataLayout, Field, Layout, Layouts, Leaf, Named, Struct
from snkbe.table import FCMP, ICMP
from snkbe.ty import F32, F64, FNPTR, I8, I16, I32, I64, PTR, Type, is_float, is_int

TYPES = [I8, I16, I32, I64, F32, F64]
INTS = [I8, I16, I32, I64]
INT_OPS = ["add", "sub", "mul", "and", "or", "xor", "shl", "lshr", "ashr"]
# of ops.mir and ext.py: the generics, the operands and the results; T is the type at hand
OPS = [
    ("sat::add", "T", "TT", "T"), ("demo::gcd", "T", "TT", "T"), ("demo::divmod", "T", "TT", "TT"),
    ("demo::total", "T", "T", "T"), ("demo::tell", "T", "T", ""), ("demo::through", "T", "T", "T"),
    ("demo::round_up", "8", "l", "l"), ("demo::weigh", "", "i", "l"), ("demo::any", "", "ll", "l"),
]
OVERFLOW = ["add_ovf", "sub_ovf", "mul_ovf", "add_ovfu", "sub_ovfu", "mul_ovfu"]
FLOAT_OPS = ["fadd", "fsub", "fmul", "fdiv"]
FLOAT_UNARY = ["fneg", "fabs", "fsqrt", "ffloor", "fceil", "ftrunc", "fnearest"]
FLOATS = [
    0.0, -0.0, 1.0, -1.0, 0.5, 1.5, 2.5, -2.5, 3.25, 1e10, -1e10, 1e300, 1e-300, 127.0, 128.0,
    -129.0, 255.5, 2147483648.0, -2147483649.0, 9.3e18, 1.9e19, math.inf, -math.inf, math.nan,
]  # fmt: skip


class Gen:
    def __init__(self, seed: int, pointer: int) -> None:
        self.rng = random.Random(seed)
        self.module = Module(DataLayout(ptrs={"data": pointer, "code": pointer}), [], [], [])
        self.word = Type(I32.kind, pointer)
        self.sigs: dict[str, Sig] = {}
        self.table_sig = Sig([I32, F64], [I64])
        self.layouts: Layouts = self.module.layouts()

    # ---- the module

    def make(self) -> Module:
        rng, m = self.rng, self.module
        for i in range(rng.randint(0, 2)):
            fields = [Field(f"f{k}", self.layout(1)) for k in range(rng.randint(1, 4))]
            m.structs.append(Struct(f"S{i}", fields))
            self.layouts = m.layouts()
        for i in range(rng.randint(2, 4)):
            lay = self.layout(2)
            init: Init = Zero() if rng.random() < 0.4 else self.init(lay)
            m.globals.append(Global(f"g{i}", lay, init, "data", "", rng.random() < 0.2))
        m.globals.append(Global("fuel", Leaf(I32), Zero(), "data"))
        for name, t in [("out_i64", I64), ("out_f64", F64)]:
            m.functions.append(Function(name, [Value("p0", t)], [], [], "import", "c"))
        names: list[str] = []
        for i in range(rng.randint(1, 4)):
            sig = self.table_sig
            if i >= 2:
                sig = Sig(
                    [rng.choice(TYPES) for _ in range(rng.randint(0, 4))],
                    [rng.choice(TYPES) for _ in range(rng.choice([0, 1, 1, 1, 2, 3]))],
                )
            self.sigs[f"f{i}"] = sig
            names.append(f"f{i}")
        targets: list[Init] = [fn_sym(rng.choice(names[:2])) for _ in range(4)]
        m.globals.append(Global("fns", Array(Leaf(FNPTR), 4), Group(targets), "data", "", True))
        for name in names:
            params = [Value(f"a{k}", t) for k, t in enumerate(self.sigs[name].params)]
            fn = Function(name, params, self.sigs[name].results, [])
            m.functions.append(fn)
            FnGen(self, fn).make()
            drop_unreached(fn)
        self.main(names)
        return m

    def layout(self, depth: int) -> Layout:
        rng = self.rng
        kind = rng.random()
        if depth and kind < 0.5:
            return Array(self.layout(depth - 1), 1 << rng.randint(0, 3))
        if kind < 0.75 and self.module.structs:
            return Named(rng.choice(self.module.structs).name)
        return Leaf(rng.choice(TYPES))

    def init(self, lay: Layout) -> Init:
        match lay:
            case Leaf(t):
                return self.constant(t)
            case Array(Leaf(t), n) if t == I8 and n is not None and self.rng.random() < 0.7:
                return Text(self.rng.randbytes(n))
            case Array(element, n):
                assert n is not None
                return Group([self.init(element) for _ in range(n)])
            case Named(name):
                fields = self.layouts.structs[name].fields
                return Group([Zero() if self.rng.random() < 0.2 else self.init(f.layout) for f in fields])

    def constant(self, t: Type) -> IntConst | FloatConst:
        rng = self.rng
        if is_float(t):
            x = rng.choice(FLOATS)
            if t == F32 and abs(x) >= 1e300 and not math.isinf(x):
                x = 0.75
            if t == F32 and abs(x) < 1e-100:
                x = math.copysign(0.0, x)
            return FloatConst(t, x if t == F64 else round_f32(x))
        half = 1 << (t.bits - 1)
        kind = rng.random()
        if kind < 0.5:
            return IntConst(t, rng.randint(-3, 9))
        if kind < 0.7:
            return IntConst(t, rng.choice([-half, half - 1, -half + 1, half - 2]))
        if kind < 0.85:
            return IntConst(t, (1 << rng.randint(0, t.bits - 2)) - rng.randint(0, 1))
        return IntConst(t, rng.randint(-half, half - 1))

    def main(self, names: list[str]) -> None:
        """Calls every function on the arguments made of its own, then writes out the globals."""
        fn = Function("main", [Value("n", I64), Value("x", F64)], [I32], [], "export")
        self.module.functions.append(fn)
        g = FnGen(self, fn)
        g.start("entry", [])
        g.pool = list(fn.params)
        g.add(Inst("store", I32, [IntConst(I32, self.rng.choice([40, 150, 300])), Sym("fuel", PTR)]))
        for name in names:
            for _ in range(2):
                g.straight(self.rng.randint(1, 4))
                g.call(name)
        for gl in self.module.globals:
            if gl.name != "fns":
                g.dump(Sym(gl.name, PTR), gl.layout, 0)
        g.add(Inst("ret", None, [IntConst(I32, 0)]))


def round_f32(x: float) -> float:
    from snkbe.bits import f32_round

    return f32_round(x)


class FnGen:
    def __init__(self, gen: Gen, fn: Function) -> None:
        self.g = gen
        self.rng = gen.rng
        self.fn = fn
        self.insts: list[Inst] = []
        self.pool: list[Value] = []  # the values a new instruction may use
        self.refs: list[tuple[Operand, Layout, bool]] = []  # addresses: of what, and whether writable
        self.count = 0

    # ---- a function

    def make(self) -> None:
        rng = self.rng
        n = rng.choice([1, 2, 3, 5, 8, 12, 16])
        # the graph first, of empty blocks
        blocks: list[Block] = []
        for i in range(n):
            blocks.append(Block(f"b{i}", [], [self.terminator(n)]))
        skeleton = Function("skeleton", [], [], blocks)
        cfg = Cfg(skeleton)
        order = cfg.order + [i for i in range(n) if cfg.rank[i] < 0]
        for i in range(1, n):
            blocks[i].params = [self.value(rng.choice(TYPES)) for _ in range(rng.choice([0, 0, 1, 2, 3]))]
        by_name = {b.name: b for b in blocks}
        pools: dict[int, list[Value]] = {}
        refs: dict[int, list[tuple[Operand, Layout, bool]]] = {}
        bail = False
        for i in order:
            b = blocks[i]
            self.start(b.name, b.params)
            if i == 0:
                self.pool = list(self.fn.params)
                self.refs = [
                    (Sym(gl.name, PTR), gl.layout, not gl.const)
                    for gl in self.g.module.globals
                    if gl.name not in ["fuel", "fns"]
                ]
                for _ in range(rng.randint(0, 3)):
                    self.slot()
            elif cfg.rank[i] >= 0:
                self.pool = pools[cfg.idom[i]] + b.params
                self.refs = list(refs[cfg.idom[i]])
            else:
                self.pool = list(self.fn.params) + b.params
                self.refs = []
            if i == 0 or cfg.loop_header(i):
                bail = True
                self.burn(f"{b.name}_in")
            self.straight(rng.choice([0, 1, 3, 6, 12]))
            pools[i] = list(self.pool)
            refs[i] = list(self.refs)
            last = b.insts[-1]
            if last.op == "ret":
                last.args = [self.pick(t) for t in self.fn.results]
            elif last.op == "brif":
                last.args = [self.condition()]
            elif last.op == "switch":
                last.args = [self.pick(I32 if last.type is None else last.type)]
            for t in last.targets:
                t.args = [self.pick(p.type) for p in by_name[t.block].params]
            self.add(last)
        if bail:
            self.start("bail", [])
            self.add(Inst("ret", None, [self.g.constant(t) for t in self.fn.results]))

    def terminator(self, n: int) -> Inst:
        rng = self.rng
        kind = rng.random()
        if n == 1 or kind < 0.12:
            return Inst("ret")

        def to() -> Target:
            return Target(f"b{rng.randint(1, n - 1)}", [])

        if kind < 0.125:
            return Inst("trap")
        if kind < 0.35:
            return Inst("br", targets=[to()])
        if kind < 0.85:
            return Inst("brif", targets=[to(), to()])
        t = rng.choice(INTS)
        spread = rng.choice([1, 1, 5, 100000])
        cases = sorted({rng.randint(-2, 6) * spread for _ in range(rng.randint(0, 5))})
        cases = [c for c in cases if -(1 << (t.bits - 1)) <= c < 1 << (t.bits - 1)]
        return Inst("switch", t, targets=[to() for _ in range(len(cases) + 1)], cases=cases)

    def start(self, name: str, params: list[Value]) -> None:
        self.insts = []
        self.fn.blocks.append(Block(name, params, self.insts))

    def burn(self, name: str) -> None:
        fuel = Sym("fuel", PTR)
        left = self.emit("load", I32, [fuel])
        less = self.emit("sub", I32, [left, IntConst(I32, 1)])
        self.add(Inst("store", I32, [less, fuel]))
        out = self.emit("icmp", I32, [less, IntConst(I32, 0)], I8, "slt")
        self.add(Inst("brif", None, [out], targets=[Target("bail", []), Target(name, [])]))
        self.start(name, [])

    # ---- instructions

    def value(self, t: Type) -> Value:
        self.count += 1
        return Value(f"v{self.count}", t)

    def add(self, inst: Inst) -> None:
        if self.rng.random() < 0.05:
            inst.line = self.rng.randint(1, 500)
        self.insts.append(inst)

    def emit(self, op: str, t: Type, args: list[Operand], out: Type | None = None, pred: str = "") -> Value:
        v = self.value(t if out is None else out)
        self.add(Inst(op, t, args, [v], pred))
        return v

    def pick(self, t: Type) -> Operand:
        fits = [v for v in self.pool if v.type == t]
        if fits and self.rng.random() < 0.8:
            # the latest ones more often, so that values are used
            return fits[-1 - min(int(self.rng.expovariate(0.4)), len(fits) - 1)]
        return self.g.constant(t)

    def condition(self) -> Operand:
        if self.rng.random() < 0.3:
            return self.pick(I8)
        return self.compare()

    def compare(self) -> Value:
        t = self.rng.choice(TYPES)
        a, b = self.pick(t), self.pick(t)
        if is_float(t):
            return self.emit("fcmp", t, [a, b], I8, self.rng.choice(FCMP))
        return self.emit("icmp", t, [a, b], I8, self.rng.choice(ICMP))

    def keep(self, v: Value) -> None:
        self.pool.append(v)

    def straight(self, n: int) -> None:
        for _ in range(n):
            self.one()

    def one(self) -> None:
        rng = self.rng
        kind = rng.random()
        t = rng.choice(INTS)
        f = rng.choice([F32, F64])
        if kind < 0.20:
            op = rng.choice(INT_OPS)
            self.keep(self.emit(op, t, [self.pick(t), self.pick(t)]))
        elif kind < 0.24:
            self.op(t)
        elif kind < 0.27:
            divisor = self.emit("or", t, [self.pick(t), IntConst(t, 1)])
            op = rng.choice(["udiv", "urem", "sdiv", "srem"])
            if op == "sdiv":  # so that it is not -1
                divisor = self.emit("lshr", t, [divisor, IntConst(t, 1)])
                divisor = self.emit("or", t, [divisor, IntConst(t, 1)])
                if rng.random() < 0.5:
                    divisor = self.emit("sub", t, [IntConst(t, -1), divisor])
            self.keep(self.emit(op, t, [self.pick(t), divisor]))
        elif kind < 0.31:
            self.keep(self.emit(rng.choice(["clz", "ctz", "popcnt"]), t, [self.pick(t)]))
        elif kind < 0.38:
            r, over = self.value(t), self.value(I8)
            self.add(Inst(rng.choice(OVERFLOW), t, [self.pick(t), self.pick(t)], [r, over]))
            self.pool.extend([r, over])
        elif kind < 0.48:
            if rng.random() < 0.7:
                self.keep(self.emit(rng.choice(FLOAT_OPS), f, [self.pick(f), self.pick(f)]))
            else:
                self.keep(self.emit(rng.choice(FLOAT_UNARY), f, [self.pick(f)]))
        elif kind < 0.55:
            self.keep(self.compare())
        elif kind < 0.60:
            s = rng.choice(TYPES)
            self.keep(self.emit("select", s, [self.condition(), self.pick(s), self.pick(s)]))
        elif kind < 0.72:
            self.convert()
        elif kind < 0.92:
            self.memory()
        elif kind < 0.95:
            self.write_out(self.pick(rng.choice(TYPES)))
        else:
            self.call(rng.choice(sorted(self.g.sigs)))

    def op(self, t: Type) -> None:
        name, generics, operands, results = self.rng.choice(OPS)
        of = {"T": t, "l": I64, "i": I32}
        args = [self.pick(of[c]) for c in operands]
        out = [self.value(of[c]) for c in results]
        if name == "demo::any":  # through values of a language's type
            any_ = Type(I64.kind, 64, lang="demo::any")
            a, b, c = self.value(any_), self.value(any_), self.value(any_)
            self.add(Inst("demo::of_int", None, [args[0]], [a]))
            self.add(Inst("reinterpret", any_, [args[1]], [b]))
            self.add(Inst("demo::add", None, [a, b], [c]))
            self.add(Inst("demo::show", None, [c], out))
        else:
            made: list[Type | int] = [int(g) if g.isdigit() else t for g in generics]
            self.add(Inst(name, None, args, out, generics=made))
        self.pool.extend(out)

    def convert(self) -> None:
        rng = self.rng
        a, b = rng.choice(TYPES), rng.choice(TYPES)
        if is_int(a) and is_int(b):
            if a.bits != b.bits:
                op = "trunc" if b.bits < a.bits else rng.choice(["sext", "zext"])
                self.keep(self.emit(op, b, [self.pick(a)]))
        elif is_int(a):
            if a.bits == b.bits and rng.random() < 0.5:
                self.keep(self.emit("fbits", b, [self.pick(a)]))
            else:
                self.keep(self.emit(rng.choice(["stof", "utof"]), b, [self.pick(a)]))
        elif is_int(b):
            if a.bits == b.bits and rng.random() < 0.5:
                self.keep(self.emit("bitsf", b, [self.one_nan(self.pick(a))]))
            else:
                self.keep(self.emit(rng.choice(["ftos", "ftou"]), b, [self.pick(a)]))
        elif a.bits != b.bits:
            self.keep(self.emit("fext" if b == F64 else "fround", b, [self.pick(a)]))

    def one_nan(self, x: Operand) -> Operand:
        t = x.type
        if not is_float(t):
            return x
        c = self.emit("fcmp", t, [x, x], I8, "ne")
        return self.emit("select", t, [c, FloatConst(t, math.nan), x])

    def slot(self) -> None:
        lay = self.g.layout(2)
        v = self.value(PTR)
        self.add(Inst("slot", PTR, [], [v], layout=lay))
        size = IntConst(self.g.word, self.g.layouts.place(lay).size)
        self.add(Inst("memset", None, [v, self.pick(I8), size]))
        self.refs.append((v, lay, True))

    def index(self, n: int) -> Operand:
        t = self.rng.choice(INTS)
        return self.emit("and", t, [self.pick(t), IntConst(t, n - 1)])

    def walk(self, at: Operand, lay: Layout) -> tuple[Value, Layout]:
        """An access chain some steps into an object."""
        inst = Inst("addr", PTR, [at], layout=lay)
        while not isinstance(lay, Leaf) and self.rng.random() < 0.9:
            if isinstance(lay, Array):
                assert lay.count is not None
                i = self.rng.randrange(lay.count)
                constant = self.rng.random() < 0.4
                inst.args.append(IntConst(I32, i) if constant else self.index(lay.count))
                inst.path.append("")
                lay = lay.element
            elif isinstance(lay, Named):
                f = self.rng.choice(self.g.layouts.structs[lay.name].fields)
                inst.path.append(f.name)
                lay = f.layout
        v = self.value(PTR)
        inst.results.append(v)
        self.add(inst)
        return v, lay

    def memory(self) -> None:
        rng = self.rng
        if not self.refs:
            return
        at, lay, writable = rng.choice(self.refs)
        size = self.g.layouts.place(lay).size
        kind = rng.random()
        if kind < 0.75:
            p, inner = self.walk(at, lay)
            if rng.random() < 0.3:
                self.refs.append((p, inner, writable))
            if isinstance(inner, Leaf):
                if writable and rng.random() < 0.5:
                    x = self.one_nan(self.pick(inner.type))
                    self.add(Inst("store", inner.type, [x, p]))
                else:
                    self.keep(self.emit("load", inner.type, [p]))
        elif kind < 0.88:
            t = rng.choice(TYPES)
            room = size - t.bits // 8 + 1
            if room < 1:
                return
            mask = (1 << (room.bit_length() - 1)) - 1
            by = self.emit("and", self.g.word, [self.pick(self.g.word), IntConst(self.g.word, mask)])
            p = self.emit("ptradd", PTR, [at, by])
            if writable and rng.random() < 0.5:
                x = self.one_nan(self.pick(t))
                self.add(Inst("store", t, [x, p], align=1))
            else:
                v = self.value(t)
                self.add(Inst("load", t, [p], [v], align=1))
                self.keep(v)
        else:
            other, lay2, _ = rng.choice(self.refs)
            size = min(size, self.g.layouts.place(lay2).size)
            n: Operand = IntConst(self.g.word, size)
            if rng.random() < 0.5:
                mask = (1 << (size.bit_length() - 1)) - 1
                n = self.emit("and", self.g.word, [self.pick(self.g.word), IntConst(self.g.word, mask)])
            if writable:
                self.add(Inst("memmove", None, [at, other, n]))
            same = self.emit("icmp", PTR, [at, other], I8, rng.choice(["eq", "ne"]))
            self.keep(same)

    def call(self, name: str) -> None:
        sig = self.g.sigs[name]
        args = [self.pick(t) for t in sig.params]
        results = [self.value(t) for t in sig.results]
        if sig is self.g.table_sig and self.rng.random() < 0.5:
            p, _ = self.walk_table()
            f = self.emit("load", FNPTR, [p])
            self.add(Inst("call_indirect", None, [f, *args], results, sig=sig))
        else:
            self.add(Inst("call", None, args, results, callee=name))
        self.pool.extend(results)
        for r in results:
            if self.rng.random() < 0.3:
                self.write_out(r)

    def walk_table(self) -> tuple[Value, Layout]:
        v = self.value(PTR)
        table = Array(Leaf(FNPTR), 4)
        self.add(Inst("addr", PTR, [Sym("fns", PTR), self.index(4)], [v], layout=table, path=[""]))
        return v, Leaf(FNPTR)

    def write_out(self, x: Operand) -> None:
        t = x.type
        if is_float(t):
            wide = x if t == F64 else self.emit("fext", F64, [x])
            self.add(Inst("call", None, [wide], [], callee="out_f64"))
        else:
            wide = x if t == I64 else self.emit("sext", I64, [x])
            self.add(Inst("call", None, [wide], [], callee="out_i64"))

    def dump(self, at: Operand, lay: Layout, depth: int) -> None:
        """Writes out every scalar of an object."""
        if isinstance(lay, Leaf):
            self.write_out(self.emit("load", lay.type, [at]))
            return
        if isinstance(lay, Array):
            assert lay.count is not None
            for i in range(lay.count):
                v = self.value(PTR)
                self.add(Inst("addr", PTR, [at, IntConst(I32, i)], [v], layout=lay, path=[""]))
                self.dump(v, lay.element, depth + 1)
        elif isinstance(lay, Named):
            for f in self.g.layouts.structs[lay.name].fields:
                v = self.value(PTR)
                self.add(Inst("addr", PTR, [at], [v], layout=lay, path=[f.name]))
                self.dump(v, f.layout, depth + 1)


def random_module(seed: int, pointer: int = 32) -> Module:
    return Gen(seed, pointer).make()
