# SPDX-License-Identifier: MIT
"""What an instruction is but for its operands, once for all that are alike: `add` of i64, `icmp slt` of i64, a call of `f`.

`flat.py` holds an instruction as a shape's number and the numbers of values. So what the table says of an instruction is looked up
when its shape is made, and no name is compared afterwards. One `Shapes` lives as long as its table: a JIT makes few of them after
its first functions.
"""

from __future__ import annotations

from snkbe.ir import Generic, Inst, Module, Operand, Sig, Value
from snkbe.layout import Array, DataLayout, Named, show_layout
from snkbe.machine import Machine, Scalar, Undefined
from snkbe.table import Effect, Effects, InstDef, Op, Table, effects_of, layout_of
from snkbe.ty import CODE, DATA, F32, F64, FNPTR, I8, I16, I32, I64, PTR, Type, core_type, is_float, is_int, show_type

# what `kind` is: the instructions that some pass or back end has a rule for
KINDS = [
    "other", "add", "sub", "mul", "and", "or", "xor", "shl", "ashr", "lshr", "srem", "sdiv", "sext", "zext", "trunc", "select",
    "icmp", "fcmp", "add_ovf", "sub_ovf", "mul_ovf", "br", "brif", "switch", "ret", "trap", "unreachable", "call", "fadd", "fsub",
    "fmul", "fdiv", "fneg", "fabs", "fsqrt", "stof", "bitsf", "fbits", "itop", "ptoi", "load", "store", "ptradd", "addr",
]  # fmt: skip
(
    OTHER, ADD, SUB, MUL, AND, OR, XOR, SHL, ASHR, LSHR, SREM, SDIV, SEXT, ZEXT, TRUNC, SELECT,
    ICMP, FCMP, ADD_OVF, SUB_OVF, MUL_OVF, BR, BRIF, SWITCH, RET, TRAP, UNREACHABLE, CALL, FADD, FSUB,
    FMUL, FDIV, FNEG, FABS, FSQRT, STOF, BITSF, FBITS, ITOP, PTOI, LOAD, STORE, PTRADD, ADDR,
) = range(44)  # fmt: skip

# a comparison's `pred`, of ints; of floats `eq` to `ge` stand for lt, le, gt, ge
PREDS = ["eq", "ne", "slt", "sge", "sgt", "sle", "ult", "uge", "ugt", "ule"]
EQ, NE, SLT, SGE, SGT, SLE, ULT, UGE, UGT, ULE = range(10)
FLOAT_PREDS = {"eq": EQ, "ne": NE, "lt": SLT, "ge": SGE, "gt": SGT, "le": SLE}
NOT = [NE, EQ, SGE, SLT, SLE, SGT, UGE, ULT, ULE, UGT]
TURNED = [EQ, NE, SGT, SLE, SLT, SGE, UGT, ULE, ULT, UGE]

# types by number: these always, others as they are met
T_I8, T_I16, T_I32, T_I64, T_F32, T_F64, T_PTR, T_FNPTR = range(8)
COMMON = [I8, I16, I32, I64, F32, F64, PTR, FNPTR]


class Shape:
    def __init__(self, number: int, inst: Inst, args: list[int], results: list[int], keep: bool, d: InstDef, plan: list[int], effects: Effects) -> None:
        self.number = number
        self.inst = inst  # one of them, whose operands have the types and nothing else
        self.args = args  # types' numbers
        self.results = results
        self.keep = keep or d.effect == Effect.END  # it does more than give its results
        self.reads, self.writes = effects.reads, effects.writes  # regions of memory
        self.op: Op | None = d.op
        self.plan = plan  # `addr`: the bytes that its path adds, and by index operand, how many one is
        self.kind = KINDS.index(inst.op) if inst.op in KINDS else OTHER
        self.bits = inst.type.bits if inst.type is not None else 0
        self.count = inst.settings.get("of", "") == "count"  # a load whose result is from 0 to 2^47
        self.truth = inst.settings.get("of", "") == "bool"  # ... is 0 or 2
        self.pred = PREDS.index(inst.pred) if inst.pred in PREDS else FLOAT_PREDS.get(inst.pred, 0)
        self.def_ = d
        # ... all of them ints of 8 or 64 bits, floats of 64 and addresses
        self.plain = not any([t not in [T_I8, T_I64, T_F64, T_PTR, T_FNPTR] for t in args + results])
        self.folds = d.effect == Effect.PURE and d.meaning is not None and len(args) > 0


class Shapes:
    def __init__(self, table: Table) -> None:
        self.table = table
        self.types: list[Type] = []
        self.numbers: dict[Type, int] = {}
        self.floats: list[bool] = []  # by type: a float in a register
        self.ints: list[bool] = []
        self.bits: list[int] = []
        self.core: list[int] = []  # by type: what it is made of
        self.all: list[Shape] = []
        self.ids: dict[str, int] = {}
        self.machine = Machine(Module(DataLayout(ptrs={CODE: 64, DATA: 64}), [], [], []).layouts())
        self.nothing = Module(DataLayout(ptrs={CODE: 64, DATA: 64}), [], [], [])
        self.rules: dict[str, list[int]] = {}  # by back end and shape: its rule there (snkgen/target.py)
        self.returns: dict[int, int] = {}  # `ret`, by the types of what it gives as one number
        self.br = self.brif = self.unreachable = -1
        for t in COMMON:
            self.type(t)
        self.br = self.simple("br", None, [], [])
        self.brif = self.simple("brif", None, [T_I8], [])
        self.unreachable = self.simple("unreachable", None, [], [])

    def type(self, t: Type) -> int:
        n = self.numbers.get(t)
        if n is None:
            n = len(self.types)
            self.numbers[t] = n
            self.types.append(t)
            self.floats.append(is_float(t))
            self.ints.append(is_int(t))
            self.bits.append(t.bits)
            self.core.append(n)
            if t.lang:
                c = self.type(core_type(t))
                self.core[n] = c
        return n

    def simple(self, op: str, t: Type | None, args: list[int], results: list[int], pred: str = "", generics: list[Generic] | None = None) -> int:
        """The shape of an instruction that has no more to it than this."""
        return self.of(Inst(op, t, [], [], pred, generics=[] if generics is None else generics), args, results, self.nothing)

    def ret(self, args: list[int]) -> int:
        key = 1
        for t in args:
            key = key * 256 + t
        s = self.returns.get(key, -1)
        if s < 0:
            s = self.simple("ret", None, args, [])
            self.returns[key] = s
        return s

    def call(self, name: str, args: list[int], results: list[int], module: Module) -> int:
        return self.of(Inst("call", callee=name), args, results, module)

    def of(self, inst: Inst, args: list[int], results: list[int], module: Module) -> int:
        """`module`: where what it calls is declared."""
        effects = effects_of(self.table, module, inst)
        keep = bool(effects.writes or effects.flags)
        plan = [] if inst.layout is None or inst.op != "addr" else plan_of(inst, module)
        parts = [
            inst.op, "" if inst.type is None else show_type(inst.type), inst.pred, str(inst.align), inst.callee, "k" if keep else "",
            sig_text(inst.sig), "" if inst.layout is None else show_layout(inst.layout), ".".join(inst.path),
            " ".join([str(n) for n in inst.cases]), " ".join([show_type(g) if isinstance(g, Type) else str(g) for g in inst.generics]),
            " ".join([k + ":" + inst.settings[k] for k in inst.settings]), " ".join([str(n) for n in args]),
            " ".join([str(n) for n in results]), " ".join([str(n) for n in plan]),
        ]  # fmt: skip
        key = "|".join(parts)
        if key in self.ids:
            return self.ids[key]
        some: list[Operand] = []
        for a in args:
            some.append(Value("", self.types[a]))
        like = Inst(
            inst.op, inst.type, some, [Value("", self.types[r]) for r in results], inst.pred, inst.align, inst.callee, inst.sig, inst.layout,
            list(inst.path), [], list(inst.cases), 0, list(inst.generics), dict(inst.settings),
        )  # fmt: skip
        n = len(self.all)
        self.ids[key] = n
        self.all.append(Shape(n, like, args, results, keep, self.table.get(inst.op), plan, effects))
        return n

    def like(self, s: int, op: str) -> int:
        """The shape of another instruction on the same types: `and` in place of `srem`."""
        old = self.all[s]
        return self.simple(op, old.inst.type, old.args, old.results)

    def work_out(self, s: Shape, args: list[Scalar]) -> list[Scalar]:
        """What it gives for these operands, by the table; [] where that is not defined."""
        meaning = s.def_.meaning
        assert meaning is not None
        try:
            return meaning(self.machine, s.inst, args)
        except Undefined:
            return []


def plan_of(inst: Inst, module: Module) -> list[int]:
    layouts = module.layouts()
    at = layout_of(inst)
    offset = 0
    sizes: list[int] = []
    for step in inst.path:
        if step:
            assert isinstance(at, Named)
            layouts.place(at)
            offset += layouts.placed[at.name].offsets[step]
            at = layouts.field(at, step).layout
            continue
        assert isinstance(at, Array)
        at = at.element
        sizes.append(layouts.place(at).size)
    return [offset, *sizes]


def sig_text(sig: Sig | None) -> str:
    if sig is None:
        return ""
    return ", ".join([show_type(t) for t in sig.params]) + " -> " + ", ".join([show_type(t) for t in sig.results])
